#!/usr/bin/env bash
#
# lib/cluster.sh — Minikube bring-up, namespace management and /etc/hosts.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_CLUSTER:-}" ]; then
  return 0
fi
_BJJ_LIB_CLUSTER=1

setup_minikube() {
  if [ "$ENVIRONMENT" != "local" ] || ! command_exists minikube; then
    return 0
  fi

  log_section "Minikube Setup"

  if ! minikube status &>/dev/null; then
    log_info "Starting Minikube..."
    run_or_echo minikube start --driver=docker --cpus=4 --memory=8192 --disk-size=20g
  else
    log_info "Minikube is already running"
  fi

  if [ "$DRY_RUN" = false ]; then
    minikube addons enable metrics-server 2>/dev/null || true
  fi
}

ensure_namespace() {
  log_section "Namespace Setup"

  if kubectl get namespace "$NAMESPACE" &>/dev/null; then
    log_info "Namespace '$NAMESPACE' already exists"
  else
    log_info "Creating namespace '$NAMESPACE'..."
    run_or_echo kubectl create namespace "$NAMESPACE"
  fi

  run_or_echo kubectl label namespace "$NAMESPACE" \
    name="$NAMESPACE" environment="$ENVIRONMENT" --overwrite
}

update_hosts_file() {
  if [ "$ENVIRONMENT" != "local" ] || [ "$DRY_RUN" = true ]; then
    return 0
  fi

  # Opt-in: this needs sudo, and on macOS with the Docker driver the entries do
  # not make the ingress reachable anyway (LOCAL_DEVELOPMENT.md §6).
  if [ "$UPDATE_HOSTS" = false ]; then
    return 0
  fi

  if ! command_exists minikube; then
    return 0
  fi

  log_section "Configuring Local DNS"

  local minikube_ip
  minikube_ip=$(minikube ip 2>/dev/null || echo "")

  if [ -z "$minikube_ip" ]; then
    log_warning "Could not determine the Minikube IP, skipping /etc/hosts"
    return 0
  fi

  log_info "Minikube IP: $minikube_ip"

  local host
  for host in api.bjj.local app.bjj.local; do
    if grep -qE "^${minikube_ip}[[:space:]]+${host}$" /etc/hosts 2>/dev/null; then
      log_info "Host entry already correct: $minikube_ip $host"
      continue
    fi

    if grep -qE "[[:space:]]${host}$" /etc/hosts 2>/dev/null; then
      log_info "Updating stale entry for $host..."
      if [[ "$OSTYPE" == "darwin"* ]]; then
        sudo sed -i '' "/[[:space:]]${host}\$/d" /etc/hosts
      else
        sudo sed -i "/[[:space:]]${host}\$/d" /etc/hosts
      fi
    fi

    echo "$minikube_ip $host" | sudo tee -a /etc/hosts > /dev/null
    log_success "Host entry configured: $minikube_ip $host"
  done
}
