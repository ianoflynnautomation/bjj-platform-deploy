#!/usr/bin/env bash
#
# lib/secrets.sh — local TLS certificate generation and Kubernetes secrets.
#
# Only runs for --env local. dev/staging/prod get their secrets from the
# GitOps repo, not from here.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_SECRETS:-}" ]; then
  return 0
fi
_BJJ_LIB_SECRETS=1

generate_self_signed_certificate() {
  log_section "Generating Self-Signed Certificate"

  if ! command_exists openssl; then
    log_error "OpenSSL not found. Cannot generate certificates."
    return 1
  fi

  log_info "Creating certificates directory: $CERTS_DIR"
  mkdir -p "$CERTS_DIR"

  # One cert covers both ingress hosts via SANs — values-local.yaml points the
  # api.bjj.local and app.bjj.local ingress rules at the same secret.
  log_info "Generating TLS certificate for app.bjj.local + api.bjj.local..."
  openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout "${CERTS_DIR}/bjj-frontend.key" \
    -out "${CERTS_DIR}/bjj-frontend.crt" \
    -subj "/CN=app.bjj.local/O=BJJ App/C=IE" \
    -addext "subjectAltName=DNS:app.bjj.local,DNS:api.bjj.local" \
    2>/dev/null || return 1

  log_success "Certificate generated in: $CERTS_DIR"
}

create_secrets() {
  if [ "$SKIP_SECRETS" = true ]; then
    log_info "Skipping secret creation (--skip-secrets specified)"
    return 0
  fi

  if [ "$ENVIRONMENT" != "local" ]; then
    log_info "Secrets for '$ENVIRONMENT' are managed outside this script, skipping"
    return 0
  fi

  log_section "Creating Kubernetes Secrets"

  # MongoDB root password — the api subchart reads this secret by name.
  log_info "Creating MongoDB root password secret..."
  if [ "$DRY_RUN" = false ]; then
    kubectl create secret generic bjj-mongodb-root-password \
      --from-literal=mongodb-password="securepassword123" \
      --namespace "$NAMESPACE" \
      --dry-run=client -o yaml | kubectl apply -f -
  else
    log_dry_run "kubectl create secret generic bjj-mongodb-root-password --namespace $NAMESPACE"
  fi

  # TLS for both ingress hosts
  if [ ! -f "${CERTS_DIR}/bjj-frontend.crt" ] || [ ! -f "${CERTS_DIR}/bjj-frontend.key" ]; then
    log_warning "TLS certificate not found in: $CERTS_DIR"

    if [ "$DRY_RUN" = true ]; then
      log_dry_run "Would generate a self-signed certificate"
      return 0
    fi

    read -p "Generate a self-signed certificate now? (Y/n) " -n 1 -r
    echo ""
    if [[ $REPLY =~ ^[Nn]$ ]]; then
      log_warning "Skipped. The ingress will not serve TLS."
      return 0
    fi

    generate_self_signed_certificate || {
      log_error "Certificate generation failed"
      return 1
    }
  fi

  log_info "Creating ingress TLS secret..."
  if [ "$DRY_RUN" = false ]; then
    kubectl create secret tls bjj-tls-secret \
      --cert="${CERTS_DIR}/bjj-frontend.crt" \
      --key="${CERTS_DIR}/bjj-frontend.key" \
      --namespace "$NAMESPACE" \
      --dry-run=client -o yaml | kubectl apply -f -
    log_success "All secrets created"
  else
    log_dry_run "kubectl create secret tls bjj-tls-secret --namespace $NAMESPACE"
  fi
}
