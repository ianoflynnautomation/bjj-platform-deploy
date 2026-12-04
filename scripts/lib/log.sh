#!/usr/bin/env bash
#
# lib/log.sh — colour codes and logging helpers.
#
# Sourced, never executed.
#

if [ -n "${_BJJ_LIB_LOG:-}" ]; then
  return 0
fi
_BJJ_LIB_LOG=1

readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m'

log_info() {
  echo -e "${BLUE}[INFO]${NC} $*"
}

log_success() {
  echo -e "${GREEN}[SUCCESS]${NC} $*"
}

log_warning() {
  echo -e "${YELLOW}[WARNING]${NC} $*"
}

log_error() {
  echo -e "${RED}[ERROR]${NC} $*" >&2
}

log_section() {
  echo ""
  echo -e "${GREEN}===================================================================${NC}"
  echo -e "${GREEN}  $*${NC}"
  echo -e "${GREEN}===================================================================${NC}"
}

log_dry_run() {
  echo -e "${YELLOW}[DRY-RUN]${NC} $*"
}
