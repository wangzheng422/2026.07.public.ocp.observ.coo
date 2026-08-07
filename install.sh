#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  exec "${REPO_ROOT}/scripts/install.sh" --help
fi

LOG_DIR="${COO_LOG_DIR:-${REPO_ROOT}/run-logs}"
if ! mkdir -p "${LOG_DIR}" 2>/dev/null || [[ ! -w "${LOG_DIR}" ]]; then
  [[ -z "${COO_LOG_DIR:-}" ]] || {
    printf '[coo-observe] ERROR: COO_LOG_DIR is not writable: %s\n' \
      "${COO_LOG_DIR}" >&2
    exit 1
  }
  LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/coo-observe-run-logs.$(id -u).XXXXXX")"
  printf '[coo-observe] Package directory is read-only; using temporary log directory: %s\n' \
    "${LOG_DIR}"
fi
LOG_FILE="${LOG_DIR}/install-$(date +%Y%m%d-%H%M%S).log"

printf '[coo-observe] Full customer installation: Operators + Logging/Loki + shared features + Demo data\n'
printf '[coo-observe] Log: %s\n' "${LOG_FILE}"

set +e
"${REPO_ROOT}/scripts/install.sh" \
  --install-operators \
  --install-demo-logging \
  --enable-shared-changes \
  "$@" 2>&1 | tee "${LOG_FILE}"
result="${PIPESTATUS[0]}"
set -e
exit "${result}"
