#!/usr/bin/env bash
#
# deploy.sh — deploy the BJJ Platform umbrella Helm chart to Kubernetes.
#
# This is the orchestrator: it wires together the modules in lib/ and runs the
# deployment steps in order. The work itself lives in:
#
#   lib/log.sh        logging helpers
#   lib/config.sh     paths, defaults, argument parsing
#   lib/preflight.sh  tool/chart/cluster checks, deps, release state
#   lib/cluster.sh    minikube, namespace, /etc/hosts
#   lib/secrets.sh    local TLS cert + Kubernetes secrets
#   lib/ingress.sh    NGINX ingress controller
#   lib/mongodb.sh    StatefulSet volumeClaimTemplates preflight
#   lib/release.sh    Helm args, the upgrade, the summary
#
# Prefer the per-environment wrappers for everyday use:
#   ./deploy-local.sh   ./deploy-dev.sh   ./deploy-staging.sh   ./deploy-prod.sh
#
# Run with --help for the full option list, or see scripts/README.md.
#

set -euo pipefail
IFS=$'\n\t'

_DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"

# shellcheck source=lib/log.sh
source "${_DEPLOY_DIR}/lib/log.sh"
# shellcheck source=lib/config.sh
source "${_DEPLOY_DIR}/lib/config.sh"
# shellcheck source=lib/preflight.sh
source "${_DEPLOY_DIR}/lib/preflight.sh"
# shellcheck source=lib/cluster.sh
source "${_DEPLOY_DIR}/lib/cluster.sh"
# shellcheck source=lib/secrets.sh
source "${_DEPLOY_DIR}/lib/secrets.sh"
# shellcheck source=lib/ingress.sh
source "${_DEPLOY_DIR}/lib/ingress.sh"
# shellcheck source=lib/mongodb.sh
source "${_DEPLOY_DIR}/lib/mongodb.sh"
# shellcheck source=lib/release.sh
source "${_DEPLOY_DIR}/lib/release.sh"

main() {
  parse_arguments "$@"

  log_section "BJJ Platform - Kubernetes Deployment"

  echo "Environment:    $ENVIRONMENT"
  echo "Umbrella chart: $UMBRELLA_CHART_DIR"
  echo ""

  # Read-only checks first, so a misconfigured run fails before it changes
  # anything on the cluster.
  check_prerequisites
  resolve_dependencies
  build_helm_args

  setup_minikube
  ensure_namespace
  create_secrets
  deploy_ingress_controller

  # Both of these can abort the run with actionable instructions.
  check_release_state
  check_mongodb_sts_drift

  deploy_umbrella_chart
  update_hosts_file
  print_deployment_summary
}

main "$@"
