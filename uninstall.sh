#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  exec "${REPO_ROOT}/scripts/uninstall.sh" --help
fi

LOG_DIR="${REPO_ROOT}/run-logs"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/uninstall-$(date +%Y%m%d-%H%M%S).log"

printf '[coo-observe] Removing Demo objects, owned Logging stack, shared objects, and project Namespaces\n'
printf '[coo-observe] Operators are retained because other workloads may use them\n'
printf '[coo-observe] Log: %s\n' "${LOG_FILE}"

set +e
"${REPO_ROOT}/scripts/uninstall.sh" \
  --confirm \
  --remove-log-include \
  --remove-project-logging \
  --remove-owned-shared \
  --remove-namespaces \
  "$@" 2>&1 | tee "${LOG_FILE}"
result="${PIPESTATUS[0]}"
set -e
exit "${result}"
