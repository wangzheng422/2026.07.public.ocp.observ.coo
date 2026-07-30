#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  exec "${REPO_ROOT}/scripts/install.sh" --help
fi

LOG_DIR="${REPO_ROOT}/run-logs"
mkdir -p "${LOG_DIR}"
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
