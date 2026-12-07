#!/usr/bin/env bash
#
# lib/config.sh — paths, defaults, argument parsing and small shared helpers.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_CONFIG:-}" ]; then
  return 0
fi
_BJJ_LIB_CONFIG=1

# Resolved from this file's own location, so any entrypoint (deploy.sh or one
# of the deploy-<env>.sh wrappers) gets the same answer.
_BJJ_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
SCRIPT_DIR="$(cd "${_BJJ_LIB_DIR}/.." &>/dev/null && pwd)"
CHARTS_ROOT_DIR="$(cd "${SCRIPT_DIR}/.." &>/dev/null && pwd)"
readonly SCRIPT_DIR CHARTS_ROOT_DIR

# The umbrella chart is the only thing these scripts install. Subchart
# directories are resolved by Helm through Chart.yaml's file:// dependencies.
readonly UMBRELLA_CHART_DIR="${CHARTS_ROOT_DIR}/bjj-platform/artifact"

readonly INGRESS_NAMESPACE="ingress-nginx"
readonly MONGODB_STS_NAME="bjj-mongodb"

# Defaults. A deploy-<env>.sh wrapper presets ENVIRONMENT by prepending --env.
ENVIRONMENT="${ENVIRONMENT:-local}"
NAMESPACE="bjj-platform-app"
RELEASE_NAME="bjj-platform"
SKIP_MONGODB=false
SKIP_API=false
SKIP_FRONTEND=false
SKIP_SEEDER=false
SKIP_INGRESS=false
SKIP_SECRETS=false
IMAGE_TAG=""
UPDATE_DEPS=false
REPAIR_MONGODB_STS=false
UPDATE_HOSTS=false
DRY_RUN=false

CERTS_DIR="${CHARTS_ROOT_DIR}/../certs/local-certs"

# Built by build_helm_args(). SET_ARGS is frequently empty, and bash 3.2 (what
# macOS ships) treats "${empty[@]}" as an unbound variable under `set -u` — so
# every expansion uses the ${arr[@]+"${arr[@]}"} guard.
VALUES_ARGS=()
SET_ARGS=()

command_exists() {
  command -v "$1" &>/dev/null
}

show_usage() {
  cat << EOF
Usage: $(basename "$0") [OPTIONS]

Deploy the BJJ Platform umbrella Helm chart to a Kubernetes cluster.

Options:
  --env <local|dev|staging|prod>  Values overlay to apply (default: $ENVIRONMENT)
  --namespace <name>              Kubernetes namespace (default: bjj-platform-app)
  --release <name>                Helm release name (default: bjj-platform)
  --skip-mongodb                  Disable the bjj-mongodb subchart
  --skip-api                      Disable the bjj-api subchart
  --skip-frontend                 Disable the bjj-frontend subchart
  --skip-seeder                   Disable the seeder hook Job
  --skip-ingress                  Skip NGINX ingress controller setup
  --skip-secrets                  Skip secret creation
  --image-tag <tag>               Override the api + frontend image tags
  --update-deps                   Re-resolve subchart dependencies
  --repair-mongodb-sts            Recreate the MongoDB StatefulSet on
                                  volumeClaimTemplates drift (keeps the PVC)
  --update-hosts                  Point app/api.bjj.local at the Minikube IP
                                  in /etc/hosts (needs sudo; Linux only)
  --certs-dir <path>              Directory holding the local TLS cert/key
  --dry-run                       Render and validate without applying
  -h, --help                      Show this help message

Examples:
  # Deploy everything to a local minikube cluster
  $(basename "$0") --env local

  # Redeploy with freshly built images, skipping the seeder
  $(basename "$0") --env local --image-tag local --skip-seeder

  # See what would change without touching the cluster
  $(basename "$0") --env local --dry-run

Deployment model:
  A single umbrella release ($RELEASE_NAME) is installed from
  bjj-platform/artifact. The subcharts are NOT separate releases — use the
  --skip-* flags to toggle them through their subchart conditions.

  dev / staging / prod are reconciled by Flux from the bjj-platform-gitops repo.
  These scripts are for local clusters. See scripts/README.md.
EOF
}

parse_arguments() {
  while [[ $# -gt 0 ]]; do
    case $1 in
      --env)
        ENVIRONMENT="$2"
        shift 2
        ;;
      --namespace)
        NAMESPACE="$2"
        shift 2
        ;;
      --release)
        RELEASE_NAME="$2"
        shift 2
        ;;
      --skip-mongodb)
        SKIP_MONGODB=true
        shift
        ;;
      --skip-api)
        SKIP_API=true
        shift
        ;;
      --skip-frontend)
        SKIP_FRONTEND=true
        shift
        ;;
      --skip-seeder)
        SKIP_SEEDER=true
        shift
        ;;
      --skip-ingress)
        SKIP_INGRESS=true
        shift
        ;;
      --skip-secrets)
        SKIP_SECRETS=true
        shift
        ;;
      --image-tag)
        IMAGE_TAG="$2"
        shift 2
        ;;
      --update-deps)
        UPDATE_DEPS=true
        shift
        ;;
      --repair-mongodb-sts)
        REPAIR_MONGODB_STS=true
        shift
        ;;
      --update-hosts)
        UPDATE_HOSTS=true
        shift
        ;;
      --certs-dir)
        CERTS_DIR="$2"
        shift 2
        ;;
      --dry-run)
        DRY_RUN=true
        shift
        ;;
      -h|--help)
        show_usage
        exit 0
        ;;
      *)
        log_error "Unknown option: $1"
        show_usage
        exit 1
        ;;
    esac
  done

  case "$ENVIRONMENT" in
    local|dev|staging|prod) ;;
    *)
      log_error "Unknown environment: $ENVIRONMENT (expected local, dev, staging or prod)"
      exit 1
      ;;
  esac
}

# Runs a command, or prints it when --dry-run is active. Arguments are passed
# through as an array, so no quoting games are needed.
run_or_echo() {
  if [ "$DRY_RUN" = true ]; then
    # Join on spaces — the global IFS is $'\n\t', which would otherwise print
    # every argument on its own line.
    local IFS=' '
    log_dry_run "$*"
    return 0
  fi
  "$@"
}

# The values overlay for the selected environment. values.yaml is always the
# base — values.schema.json requires all four top-level sections, so an overlay
# on its own will not validate.
env_values_file() {
  echo "${UMBRELLA_CHART_DIR}/values-${ENVIRONMENT}.yaml"
}
