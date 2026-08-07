#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

EXPECT_SHARED=false
EXPECT_LOGGING=false
SKIP_NETWORK=false
SKIP_PERSES=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --expect-shared) EXPECT_SHARED=true ;;
    --expect-logging) EXPECT_LOGGING=true ;;
    --skip-network) SKIP_NETWORK=true ;;
    --skip-perses) SKIP_PERSES=true ;;
    -h|--help)
      echo "Usage: scripts/verify.sh [--expect-shared] [--expect-logging] [--skip-network] [--skip-perses]"
      exit 0
      ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

require_command "${OC_BIN}"
require_command curl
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
oc_cmd rollout status deployment/coo-observe-portal-zh -n "${PORTAL_NS}" --timeout=300s

oc_cmd get opentelemetrycollector coo-observe -n "${LAB_NS}"
oc_cmd get tempomonolithic coo-observe -n "${LAB_NS}"
oc_cmd get servicemonitor coo-observe-api -n "${LAB_NS}"
oc_cmd get prometheusrule coo-observe-sli -n "${LAB_NS}"

if [[ "${EXPECT_SHARED}" == true ]]; then
  plugin_type="$(oc_cmd get uiplugin troubleshooting-panel -o jsonpath='{.spec.type}')"
  [[ "${plugin_type}" == "TroubleshootingPanel" ]] ||
    die "UIPlugin/troubleshooting-panel is absent or incompatible"
  oc_cmd wait --for=condition=Available uiplugin/troubleshooting-panel \
    --timeout=300s
  oc_cmd rollout status deployment/korrel8r \
    -n openshift-cluster-observability-operator --timeout=300s
  oc_cmd rollout status deployment/troubleshooting-panel \
    -n openshift-cluster-observability-operator --timeout=300s
  wait_for_service_endpoints openshift-cluster-observability-operator \
    korrel8r 300s
  wait_for_service_endpoints openshift-cluster-observability-operator \
    troubleshooting-panel 300s
  wait_for_resource consoleplugin troubleshooting-panel-console-plugin "" 300s
  oc_cmd get serviceaccount troubleshooting-panel-sa \
    -n openshift-cluster-observability-operator
  enabled_plugins="$(oc_cmd get console.operator.openshift.io cluster \
    -o jsonpath='{.spec.plugins[*]}')"
  grep -qw troubleshooting-panel-console-plugin <<<"${enabled_plugins}" ||
    die "Troubleshooting ConsolePlugin is not enabled in the OpenShift Console"
  oc_cmd get uiplugin distributed-tracing
fi
if [[ "${EXPECT_LOGGING}" == true ]]; then
  resolve_logging_configuration ||
    die "Logging source discovery is ambiguous during verification"
  [[ -n "${CLUSTER_LOG_FORWARDER_NAME}" && -n "${LOKISTACK_NAME}" ]] ||
    die "Aggregate logging targets are not configured"
  wait_for_ready_condition lokistack "${LOKISTACK_NAME}" \
    "${LOKISTACK_NAMESPACE}" 300s
  wait_for_ready_condition clusterlogforwarder \
    "${CLUSTER_LOG_FORWARDER_NAME}" \
    "${CLUSTER_LOG_FORWARDER_NAMESPACE}" 300s
  oc_cmd get uiplugin logging
  if resource_exists deployment coo-observe-minio "${LOG_STORE_NS}"; then
    oc_cmd rollout status deployment/coo-observe-minio \
      -n "${LOG_STORE_NS}" --timeout=300s
  fi

  gateway_host="$(oc_cmd get route "${LOKISTACK_NAME}" \
    -n "${LOKISTACK_NAMESPACE}" -o jsonpath='{.spec.host}')"
  [[ -n "${gateway_host}" ]] || die "LokiStack gateway Route host is empty"
  ingress_cert_secret="$(oc_cmd get ingresscontroller default \
    -n openshift-ingress-operator \
    -o jsonpath='{.spec.defaultCertificate.name}')"
  ingress_cert_secret="${ingress_cert_secret:-router-certs-default}"
  ingress_ca_file="$(mktemp)"
  oc_cmd get secret "${ingress_cert_secret}" -n openshift-ingress \
    -o go-template='{{index .data "tls.crt" | base64decode}}' \
    >"${ingress_ca_file}"
  [[ -s "${ingress_ca_file}" ]] || {
    rm -f "${ingress_ca_file}"
    die "OpenShift ingress certificate ${ingress_cert_secret} is empty"
  }
  log_query='{kubernetes_namespace_name="coo-observe-lab"} |= "trace_id" | json'
  deadline="$((SECONDS + 300))"
  result_count=0
  last_curl_error=""
  bearer_token="$(oc_cmd whoami -t 2>/dev/null || true)"
  if [[ -z "${bearer_token}" ]]; then
    log "Current login has no bearer token; creating a short-lived application-log reader token"
    bearer_token="$(oc_cmd create token coo-observe-log-reader \
      -n "${LAB_NS}" --duration=10m)"
  fi
  [[ -n "${bearer_token}" ]] || die "Unable to obtain a temporary LogQL verification token"
  while (( SECONDS < deadline )); do
    curl_error_file="$(mktemp)"
    if ! response="$(printf 'header = "Authorization: Bearer %s"\n' "${bearer_token}" |
      curl --silent --show-error --fail --cacert "${ingress_ca_file}" \
        --config - --get --data-urlencode "query=${log_query}" \
        --data-urlencode "limit=20" \
        "https://${gateway_host}/api/logs/v1/application/loki/api/v1/query_range" \
        2>"${curl_error_file}")"; then
      last_curl_error="$(<"${curl_error_file}")"
      response=""
    fi
    rm -f "${curl_error_file}"
    result_count="$(jq -r '.data.result | length // 0' <<<"${response}" 2>/dev/null || echo 0)"
    [[ "${result_count}" =~ ^[0-9]+$ && "${result_count}" -gt 0 ]] && break
    sleep 10
  done
  unset bearer_token
  rm -f "${ingress_ca_file}"
  if [[ "${result_count}" -eq 0 && -n "${last_curl_error}" ]]; then
    warn "Last aggregate LogQL request failed: ${last_curl_error}"
  fi
  [[ "${result_count}" -gt 0 ]] ||
    die "Aggregate LogQL query returned no ${LAB_NS} streams within 300 seconds"
  printf '%-34s %s\n' "Aggregated log streams" "${result_count}"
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
route_host_zh="$(oc_cmd get route coo-observe-portal-zh -n "${PORTAL_NS}" \
  -o jsonpath='{.spec.host}')"
console="$(console_url)"
configured_console="$(oc_cmd get deployment coo-observe-portal -n "${PORTAL_NS}" \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="portal")].env[?(@.name=="CONSOLE_URL")].value}')"
configured_console_zh="$(oc_cmd get deployment coo-observe-portal-zh -n "${PORTAL_NS}" \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="portal")].env[?(@.name=="CONSOLE_URL")].value}')"
configured_locale_en="$(oc_cmd get deployment coo-observe-portal -n "${PORTAL_NS}" \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="portal")].env[?(@.name=="PORTAL_LOCALE")].value}')"
configured_locale_zh="$(oc_cmd get deployment coo-observe-portal-zh -n "${PORTAL_NS}" \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="portal")].env[?(@.name=="PORTAL_LOCALE")].value}')"

[[ -n "${route_host}" ]] || die "Portal Route host is empty"
[[ -n "${route_host_zh}" ]] || die "Chinese Portal Route host is empty"
[[ "${route_host}" != "${route_host_zh}" ]] || die "English and Chinese Routes share a host"
[[ "${configured_console}" == "${console}" ]] ||
  die "Portal CONSOLE_URL does not match this cluster"
[[ "${configured_console_zh}" == "${console}" ]] ||
  die "Chinese Portal CONSOLE_URL does not match this cluster"
[[ "${configured_locale_en}" == "en" ]] || die "English Portal locale is not en"
[[ "${configured_locale_zh}" == "zh" ]] || die "Chinese Portal locale is not zh"

redirect_en="$(oc_cmd get serviceaccount coo-observe-portal -n "${PORTAL_NS}" \
  -o jsonpath='{.metadata.annotations.serviceaccounts\.openshift\.io/oauth-redirectreference\.portal}')"
redirect_zh="$(oc_cmd get serviceaccount coo-observe-portal -n "${PORTAL_NS}" \
  -o jsonpath='{.metadata.annotations.serviceaccounts\.openshift\.io/oauth-redirectreference\.portal-zh}')"
grep -q '"name":"coo-observe-portal"' <<<"${redirect_en}" ||
  die "English OAuth redirect annotation is missing"
grep -q '"name":"coo-observe-portal-zh"' <<<"${redirect_zh}" ||
  die "Chinese OAuth redirect annotation is missing"

for portal in coo-observe-portal coo-observe-portal-zh; do
  resource_exists secret "${portal}-cookie" "${PORTAL_NS}" ||
    die "OAuth cookie Secret/${portal}-cookie is missing"
done

rendered_en="$(oc_cmd exec deployment/coo-observe-portal -n "${PORTAL_NS}" -c portal -- \
  python -c 'import urllib.request; print(urllib.request.urlopen("http://127.0.0.1:8080/").read().decode())')"
rendered_zh="$(oc_cmd exec deployment/coo-observe-portal-zh -n "${PORTAL_NS}" -c portal -- \
  python -c 'import urllib.request; print(urllib.request.urlopen("http://127.0.0.1:8080/").read().decode())')"
grep -q '<html lang="en">' <<<"${rendered_en}" || die "English Portal rendered language is wrong"
grep -q 'Observability Field Guide' <<<"${rendered_en}" || die "English Portal copy is missing"
grep -q '<html lang="zh-CN">' <<<"${rendered_zh}" || die "Chinese Portal rendered language is wrong"
grep -q '可观测性现场指南' <<<"${rendered_zh}" || die "Chinese Portal copy is missing"

printf '\n%-34s %s\n' "Portal" "https://${route_host}"
printf '%-34s %s\n' "Chinese Portal" "https://${route_host_zh}"
printf '%-34s %s\n' "Console" "${configured_console}"
printf '%-34s %s\n' "Lab namespace" "${LAB_NS}"
printf '%-34s %s\n' "Portal namespace" "${PORTAL_NS}"
log "Verification passed"
