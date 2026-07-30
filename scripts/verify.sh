#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

EXPECT_SHARED=false
SKIP_NETWORK=false
SKIP_PERSES=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --expect-shared) EXPECT_SHARED=true ;;
    --skip-network) SKIP_NETWORK=true ;;
    --skip-perses) SKIP_PERSES=true ;;
    -h|--help)
      echo "Usage: scripts/verify.sh [--expect-shared] [--skip-network] [--skip-perses]"
      exit 0
      ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

require_command "${OC_BIN}"
oc_cmd whoami >/dev/null

deployments=(
  coo-observe-api
  coo-observe-downstream
  coo-observe-traffic
  coo-observe-auto
)
if [[ "${SKIP_NETWORK}" == false ]]; then
  deployments+=(
    coo-network-backend
    coo-network-frontend
    coo-network-denied
    coo-network-udn-server
    coo-network-generator
  )
fi

for deployment in "${deployments[@]}"; do
  oc_cmd rollout status "deployment/${deployment}" -n "${LAB_NS}" --timeout=300s
done
oc_cmd rollout status deployment/coo-observe-portal -n "${PORTAL_NS}" --timeout=300s

oc_cmd get opentelemetrycollector coo-observe -n "${LAB_NS}"
oc_cmd get tempomonolithic coo-observe -n "${LAB_NS}"
oc_cmd get servicemonitor coo-observe-api -n "${LAB_NS}"
oc_cmd get prometheusrule coo-observe-sli -n "${LAB_NS}"

if [[ "${EXPECT_SHARED}" == true ]]; then
  oc_cmd get uiplugin distributed-tracing
fi
if [[ "${SKIP_PERSES}" == false ]]; then
  oc_cmd get persesdatasource coo-observe-thanos -n "${LAB_NS}"
  oc_cmd get persesdashboard coo-observe-overview -n "${LAB_NS}"
fi
if [[ "${SKIP_NETWORK}" == false ]]; then
  oc_cmd get flowcollector cluster
  oc_cmd get flowcollectorslice coo-observe-lab -n "${LAB_NS}"
  oc_cmd get flowmetric coo-network-service-bytes -n netobserv
fi

route_host="$(oc_cmd get route coo-observe-portal -n "${PORTAL_NS}" \
  -o jsonpath='{.spec.host}')"
console="$(console_url)"
configured_console="$(oc_cmd get deployment coo-observe-portal -n "${PORTAL_NS}" \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="portal")].env[?(@.name=="CONSOLE_URL")].value}')"

[[ -n "${route_host}" ]] || die "Portal Route host is empty"
[[ "${configured_console}" == "${console}" ]] ||
  die "Portal CONSOLE_URL does not match this cluster"

printf '\n%-34s %s\n' "Portal" "https://${route_host}"
printf '%-34s %s\n' "Console" "${configured_console}"
printf '%-34s %s\n' "Lab namespace" "${LAB_NS}"
printf '%-34s %s\n' "Portal namespace" "${PORTAL_NS}"
log "Verification passed"
