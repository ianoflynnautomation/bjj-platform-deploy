#!/usr/bin/env bash
#
# deploy-dev.sh — deploy the umbrella chart with the dev values overlay.
#
# NOTE: 'dev' is reconciled by Flux from the bjj-platform-gitops repo. A manual
# release here will be reverted, or will fight the reconciler. deploy.sh warns
# and prompts for confirmation. Prefer changing the GitOps repo instead.
#
# Thin wrapper around deploy.sh: presets --env dev and forwards every other
# argument through, so all deploy.sh options still work:
#
#   ./deploy-dev.sh --dry-run
#   ./deploy-dev.sh --skip-seeder --image-tag local
#
# Run ./deploy.sh --help for the full option list.
#

set -euo pipefail

_WRAPPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"

exec "${_WRAPPER_DIR}/deploy.sh" --env dev "$@"
