#!/usr/bin/env bash
#
# lib/ingress.sh — NGINX ingress controller install/upgrade.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_INGRESS:-}" ]; then
  return 0
fi
_BJJ_LIB_INGRESS=1

deploy_ingress_controller() {
  if [ "$SKIP_INGRESS" = true ]; then
    log_info "Skipping Ingress controller setup (--skip-ingress specified)"
    return 0
  fi

  log_section "NGINX Ingress Controller Setup"

  if ! kubectl get namespace "$INGRESS_NAMESPACE" &>/dev/null; then
    run_or_echo kubectl create namespace "$INGRESS_NAMESPACE"
  fi

  local helm_args=(
    upgrade --install ingress-nginx ingress-nginx
    --repo https://kubernetes.github.io/ingress-nginx
    --namespace "$INGRESS_NAMESPACE"
    --set controller.admissionWebhooks.enabled=false
    --wait --timeout 5m
  )

  # Pin the NodePorts so the documented URLs stay stable across reinstalls.
  if [ "$ENVIRONMENT" = "local" ]; then
    helm_args+=(
      --set controller.service.type=NodePort
      --set controller.service.nodePorts.http=30080
      --set controller.service.nodePorts.https=30443
    )
  fi

  run_or_echo helm "${helm_args[@]}"

  if [ "$DRY_RUN" = false ]; then
    kubectl wait --namespace "$INGRESS_NAMESPACE" \
      --for=condition=ready pod \
      --selector=app.kubernetes.io/component=controller \
      --timeout=300s || log_warning "Ingress controller pods may still be starting"
    log_success "NGINX Ingress Controller is ready"
  fi
}
