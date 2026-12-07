#!/usr/bin/env bash
#
# lib/preflight.sh — tool/chart/cluster checks, subchart dependencies, and the
# Helm release state gate. Everything that runs before anything is changed.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_PREFLIGHT:-}" ]; then
  return 0
fi
_BJJ_LIB_PREFLIGHT=1

check_prerequisites() {
  log_section "Checking Prerequisites"

  local missing_tools=()

  if ! command_exists kubectl; then
    missing_tools+=("kubectl")
  else
    local kubectl_version
    kubectl_version=$(kubectl version --client 2>/dev/null | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo "unknown")
    log_success "kubectl found (version: $kubectl_version)"
  fi

  if ! command_exists helm; then
    missing_tools+=("Helm")
  else
    local helm_version
    helm_version=$(helm version --short 2>/dev/null || echo "unknown")
    log_success "Helm found (version: $helm_version)"
  fi

  if [ ${#missing_tools[@]} -ne 0 ]; then
    log_error "Missing required tools: ${missing_tools[*]}"
    exit 1
  fi

  if [ "$ENVIRONMENT" = "local" ] && ! command_exists minikube; then
    log_warning "Minikube not found. Assuming a different local cluster."
  fi

  if [ ! -f "${UMBRELLA_CHART_DIR}/Chart.yaml" ]; then
    log_error "Umbrella Chart.yaml not found: ${UMBRELLA_CHART_DIR}/Chart.yaml"
    log_error "Expected the chart at: $UMBRELLA_CHART_DIR"
    exit 1
  fi
  log_success "Umbrella chart found: $UMBRELLA_CHART_DIR"

  local values_file
  values_file=$(env_values_file)
  if [ ! -f "$values_file" ]; then
    log_error "Values overlay not found: $values_file"
    exit 1
  fi
  log_success "Values overlay found: $(basename "$values_file")"

  if ! kubectl cluster-info &>/dev/null; then
    log_error "Not connected to a Kubernetes cluster"
    exit 1
  fi

  local current_context
  current_context=$(kubectl config current-context)
  log_info "Current context: $current_context"

  if [ "$ENVIRONMENT" != "local" ]; then
    log_warning "Environment '$ENVIRONMENT' is reconciled by Flux (bjj-platform-gitops)."
    log_warning "A manual release here will be reverted, or will fight the reconciler."
    if [ "$DRY_RUN" = false ]; then
      read -p "Continue anyway? (y/N) " -n 1 -r
      echo ""
      [[ $REPLY =~ ^[Yy]$ ]] || exit 1
    fi
  fi
}

resolve_dependencies() {
  log_section "Resolving Chart Dependencies"

  # charts/ and Chart.lock are gitignored, so a fresh clone has neither.
  local vendored_count=0
  if [ -d "${UMBRELLA_CHART_DIR}/charts" ]; then
    vendored_count=$(find "${UMBRELLA_CHART_DIR}/charts" -maxdepth 1 -name '*.tgz' | wc -l | tr -d ' ')
  fi

  if [ "$UPDATE_DEPS" = true ]; then
    log_info "Updating dependencies (--update-deps)..."
    run_or_echo helm dependency update "$UMBRELLA_CHART_DIR"
  elif [ "$vendored_count" -eq 0 ]; then
    log_info "No vendored subcharts found, building dependencies..."
    run_or_echo helm dependency build "$UMBRELLA_CHART_DIR"
  else
    log_success "Subcharts already vendored ($vendored_count found)"
  fi
}

# Helm refuses to operate on a release stuck mid-flight, so fail early with the
# actual remedy rather than letting `helm upgrade` produce a cryptic error.
check_release_state() {
  local status
  status=$(helm status "$RELEASE_NAME" --namespace "$NAMESPACE" \
    -o json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["info"]["status"])' 2>/dev/null || echo "none")

  case "$status" in
    none)
      log_info "No existing release — this will be a fresh install"
      ;;
    deployed)
      log_info "Existing release is healthy (status: deployed)"
      ;;
    failed)
      log_warning "Existing release is in 'failed' state — the upgrade will retry from it"
      ;;
    pending-install|pending-upgrade|pending-rollback)
      log_error "Release is stuck in '$status' — another operation is in progress."
      log_error "If no other deploy is running, roll it back first:"
      log_error "  helm rollback $RELEASE_NAME --namespace $NAMESPACE"
      exit 1
      ;;
  esac
}
