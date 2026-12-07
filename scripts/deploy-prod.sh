#!/usr/bin/env bash
#
# deploy-prod.sh — deploy the umbrella chart with the prod values overlay.
#
# NOTE: 'prod' is reconciled by Flux from the bjj-platform-gitops repo. A manual
# release here will be reverted, or will fight the reconciler. deploy.sh warns
# and prompts for confirmation. Prefer changing the GitOps repo instead.
#
# Thin wrapper around deploy.sh: presets --env prod and forwards every other
# argument through, so all deploy.sh options still work:
#
#   ./deploy-prod.sh --dry-run
#   ./deploy-prod.sh --skip-seeder --image-tag local
#
# Run ./deploy.sh --help for the full option list.
#

set -euo pipefail

_WRAPPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"

exec "${_WRAPPER_DIR}/deploy.sh" --env prod "$@"
