#!/usr/bin/env bash
#
# deploy-local.sh — deploy the umbrella chart with the local values overlay.
#
# Deploys to the local minikube/kind cluster. This is the supported path.
#
# Thin wrapper around deploy.sh: presets --env local and forwards every other
# argument through, so all deploy.sh options still work:
#
#   ./deploy-local.sh --dry-run
#   ./deploy-local.sh --skip-seeder --image-tag local
#
# Run ./deploy.sh --help for the full option list.
#

set -euo pipefail

_WRAPPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"

exec "${_WRAPPER_DIR}/deploy.sh" --env local "$@"
