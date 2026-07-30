#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

INSTALL_OPERATORS=false
ENABLE_SHARED=false
SKIP_NETWORK=false
SKIP_PERSES=false
PLAN_ONLY=false

usage() {
  cat <<'USAGE'
Usage: scripts/install.sh [options]

Safe default installs namespaced application, telemetry sources, and Portal.

Options:
  --install-operators       Install COO, OTel, Tempo, and NetObserv Operators.
  --enable-shared-changes   Enable tracing/Perses UIPlugins, FlowCollector, and
                            additive ClusterLogForwarder namespace inclusion.
  --skip-network            Skip Network Observability.
  --skip-perses             Skip Perses.
  --plan                    Run preflight and print phases without mutation.
  -h, --help                Show this help.

Recommended full installation on a clean cluster:
  scripts/install.sh --install-operators --enable-shared-changes
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-operators) INSTALL_OPERATORS=true ;;
    --enable-shared-changes) ENABLE_SHARED=true ;;
    --skip-network) SKIP_NETWORK=true ;;
    --skip-perses) SKIP_PERSES=true ;;
    --plan) PLAN_ONLY=true ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

preflight_args=()
[[ "${INSTALL_OPERATORS}" == true ]] && preflight_args+=(--install-operators)
[[ "${ENABLE_SHARED}" == true ]] && preflight_args+=(--enable-shared-changes)
[[ "${SKIP_NETWORK}" == true ]] && preflight_args+=(--skip-network)
[[ "${SKIP_PERSES}" == true ]] && preflight_args+=(--skip-perses)
"${SCRIPT_DIR}/preflight.sh" "${preflight_args[@]}"

if [[ "${PLAN_ONLY}" == true ]]; then
  cat <<PLAN
[coo-observe] Plan only; no resources changed.
1. Optional Operator bootstrap: ${INSTALL_OPERATORS}
2. Namespaces, quotas, generated source ConfigMaps
3. Tempo/OTel RBAC, core workloads, UWM metrics and alerts
4. Shared tracing/logging changes: ${ENABLE_SHARED}
5. Network Observability: $([[ "${SKIP_NETWORK}" == true ]] && echo skipped || echo requested)
6. Perses: $([[ "${SKIP_PERSES}" == true ]] && echo skipped || echo requested)
7. OAuth Portal with fresh cookie Secret and dynamic Console/apps domain
8. Rollout and signal verification
PLAN
  exit 0
fi

resolve_logging_configuration ||
  die "Logging source discovery is ambiguous; set the documented environment variables"

if [[ "${INSTALL_OPERATORS}" == true ]]; then
  ensure_namespace_exists openshift-cluster-observability-operator
  ensure_namespace_exists openshift-opentelemetry-operator
  ensure_namespace_exists openshift-tempo-operator
  apply_manifest "${REPO_ROOT}/manifests/05-core-operators.yaml"
  wait_for_crd uiplugins.observability.openshift.io 900s
  wait_for_crd opentelemetrycollectors.opentelemetry.io 900s
  wait_for_crd instrumentations.opentelemetry.io 900s
  wait_for_crd tempomonolithics.tempo.grafana.com 900s
fi

apply_manifest "${REPO_ROOT}/manifests/00-namespaces.yaml"

ensure_user_workload_monitoring() {
  local namespace=openshift-monitoring
  local name=cluster-monitoring-config
  local config
  if resource_exists configmap "${name}" "${namespace}"; then
    config="$(oc_cmd get configmap "${name}" -n "${namespace}" \
      -o jsonpath='{.data.config\.yaml}')"
    grep -Eq '(^|[[:space:]])enableUserWorkload:[[:space:]]*true([[:space:]]|$)' \
      <<<"${config}" ||
      die "Existing ${namespace}/${name} is preserved but does not enable User Workload Monitoring"
    log "Reusing enabled User Workload Monitoring configuration"
    return 0
  fi

  log "Enabling User Workload Monitoring on this clean cluster"
  oc_cmd create configmap "${name}" -n "${namespace}" \
    --from-literal=config.yaml=$'enableUserWorkload: true\n' \
    --dry-run=client -o yaml |
    oc_cmd apply --server-side --field-manager=coo-observe-installer -f -
  oc_cmd label configmap "${name}" -n "${namespace}" \
    "${OWNER_LABEL_KEY}=${OWNER_LABEL_VALUE}" --overwrite
  oc_cmd annotate configmap "${name}" -n "${namespace}" \
    "wzh.openshift.io/created-by=coo-observe-installer" --overwrite
}

if [[ "${ENABLE_SHARED}" == true ]]; then
  ensure_user_workload_monitoring
else
  warn "Shared changes disabled: User Workload Monitoring configuration is preserved"
fi

log "Creating application source ConfigMap"
oc_cmd create configmap coo-observe-app-source -n "${LAB_NS}" \
  --from-file=telemetry_app.py="${REPO_ROOT}/app/telemetry_app.py" \
  --dry-run=client -o yaml |
  oc_cmd apply --server-side --field-manager=coo-observe-installer -f -
label_generated configmap coo-observe-app-source "${LAB_NS}"

apply_manifest "${REPO_ROOT}/manifests/12-tracing-ui.yaml"
apply_manifest "${REPO_ROOT}/manifests/10-core-observability.yaml"
apply_manifest "${REPO_ROOT}/manifests/15-log-evidence-reader.yaml"
apply_manifest "${REPO_ROOT}/manifests/20-observability-extensions.yaml"

apply_shared_uiplugin() {
  local name="$1"
  local file="$2"
  if resource_exists uiplugin "${name}"; then
    local owner
    owner="$(resource_owner uiplugin "${name}")"
    if [[ "${owner}" != "${OWNER_LABEL_VALUE}" ]]; then
      log "Reusing compatible foreign UIPlugin/${name}; source is not overwritten"
      return 0
    fi
  fi
  apply_manifest "${file}"
}

patch_log_forwarder() {
  local namespace="${CLUSTER_LOG_FORWARDER_NAMESPACE}"
  local name="${CLUSTER_LOG_FORWARDER_NAME}"
  if [[ -z "${namespace}" || -z "${name}" ]]; then
    warn "Skipping logging include: no ClusterLogForwarder was selected"
    return 0
  fi
  if ! resource_exists clusterlogforwarder "${name}" "${namespace}"; then
    warn "Skipping logging include: ClusterLogForwarder ${namespace}/${name} is absent"
    return 0
  fi

  local input_index input_name includes_type already patch
  input_index="$(oc_cmd get clusterlogforwarder "${name}" -n "${namespace}" -o json |
    jq -r 'first(.spec.inputs | to_entries[] |
      select(.value.application != null) | .key) // empty')"
  [[ -n "${input_index}" ]] ||
    die "ClusterLogForwarder ${namespace}/${name} has no application input"
  input_name="$(oc_cmd get clusterlogforwarder "${name}" -n "${namespace}" -o json |
    jq -r --argjson i "${input_index}" '.spec.inputs[$i].name // empty')"
  [[ -n "${input_name}" ]] ||
    die "Application input ${input_index} has no stable name; refusing an untrackable shared change"

  already="$(oc_cmd get clusterlogforwarder "${name}" -n "${namespace}" -o json |
    jq -r --arg ns "${LAB_NS}" --argjson i "${input_index}" \
      '(.spec.inputs[$i].application.includes // []) | index($ns) != null')"
  if [[ "${already}" == "true" ]]; then
    log "ClusterLogForwarder already includes ${LAB_NS}"
    return 0
  fi

  mkdir -p "${REPO_ROOT}/install-backups"
  oc_cmd get clusterlogforwarder "${name}" -n "${namespace}" -o yaml \
    > "${REPO_ROOT}/install-backups/${namespace}-${name}-before.yaml"

  includes_type="$(oc_cmd get clusterlogforwarder "${name}" -n "${namespace}" -o json |
    jq -r --argjson i "${input_index}" \
      '.spec.inputs[$i].application.includes | type' 2>/dev/null || echo null)"
  if [[ "${includes_type}" == "array" ]]; then
    patch="$(jq -cn --arg path "/spec/inputs/${input_index}/application/includes/-" \
      --arg value "${LAB_NS}" '[{op:"add",path:$path,value:$value}]')"
  else
    patch="$(jq -cn --arg path "/spec/inputs/${input_index}/application/includes" \
      --arg value "${LAB_NS}" '[{op:"add",path:$path,value:[$value]}]')"
  fi
  oc_cmd patch clusterlogforwarder "${name}" -n "${namespace}" \
    --type=json -p "${patch}"

  log "Recording the exact shared Logging delta for safe uninstall"
  oc_cmd create configmap coo-observe-install-state -n "${LAB_NS}" \
    --from-literal=cluster_log_forwarder_namespace="${namespace}" \
    --from-literal=cluster_log_forwarder_name="${name}" \
    --from-literal=cluster_log_forwarder_input="${input_name}" \
    --from-literal=cluster_log_forwarder_include="${LAB_NS}" \
    --dry-run=client -o yaml |
    oc_cmd apply --server-side --field-manager=coo-observe-installer -f -
  label_generated configmap coo-observe-install-state "${LAB_NS}"
}

if [[ "${ENABLE_SHARED}" == true ]]; then
  apply_shared_uiplugin distributed-tracing \
    "${REPO_ROOT}/manifests/13-tracing-uiplugin.yaml"
  patch_log_forwarder
else
  warn "Shared changes disabled: Trace Console plugin and log forwarding are not changed"
fi

if [[ "${SKIP_NETWORK}" == false ]]; then
  if [[ "${ENABLE_SHARED}" == true ]]; then
    if [[ "${INSTALL_OPERATORS}" == true ]]; then
      if resource_exists subscription netobserv-operator openshift-netobserv-operator; then
        log "Reusing existing NetObserv Subscription"
      else
        ensure_namespace_exists openshift-netobserv-operator
        apply_manifest "${REPO_ROOT}/manifests/25-netobserv-operator.yaml"
      fi
      wait_for_crd flowcollectors.flows.netobserv.io 900s
      wait_for_crd flowcollectorslices.flows.netobserv.io 900s
      wait_for_crd flowmetrics.flows.netobserv.io 900s
      wait_for_service_endpoints openshift-netobserv-operator \
        netobserv-controller-manager-service 900s
    fi
    log "Creating Network Demo source ConfigMap"
    oc_cmd create configmap coo-network-demo-source -n "${LAB_NS}" \
      --from-file=network_demo.py="${REPO_ROOT}/app/network_demo.py" \
      --dry-run=client -o yaml |
      oc_cmd apply --server-side --field-manager=coo-observe-installer -f -
    label_generated configmap coo-network-demo-source "${LAB_NS}"
    apply_manifest "${REPO_ROOT}/manifests/26-netobserv-flow.yaml"
    apply_manifest "${REPO_ROOT}/manifests/27-netobserv-demo.yaml"
    apply_manifest "${REPO_ROOT}/manifests/28-netobserv-flowmetric.yaml"
  else
    warn "Network Observability skipped because --enable-shared-changes was not set"
  fi
fi

if [[ "${SKIP_PERSES}" == false ]]; then
  if [[ "${ENABLE_SHARED}" == true ]]; then
    apply_shared_uiplugin monitoring \
      "${REPO_ROOT}/manifests/40-perses-monitoring-uiplugin.yaml"
    wait_for_crd persesdatasources.perses.dev 900s
    wait_for_crd persesdashboards.perses.dev 900s
    apply_manifest "${REPO_ROOT}/manifests/41-perses-lab-datasource.yaml"
    apply_manifest "${REPO_ROOT}/manifests/42-perses-lab-dashboard.yaml"
  else
    warn "Perses skipped because --enable-shared-changes was not set"
  fi
fi

log "Creating Portal source and asset ConfigMaps"
oc_cmd create configmap coo-observe-portal-source -n "${PORTAL_NS}" \
  --from-file=server.py="${REPO_ROOT}/portal/server.py" \
  --dry-run=client -o yaml |
  oc_cmd apply --server-side --field-manager=coo-observe-installer -f -
label_generated configmap coo-observe-portal-source "${PORTAL_NS}"

oc_cmd create configmap coo-observe-portal-assets -n "${PORTAL_NS}" \
  --from-file="${REPO_ROOT}/portal/assets" \
  --dry-run=client -o yaml |
  oc_cmd apply --server-side --field-manager=coo-observe-installer -f -
label_generated configmap coo-observe-portal-assets "${PORTAL_NS}"

if ! resource_exists secret coo-observe-portal-cookie "${PORTAL_NS}"; then
  log "Generating a fresh Portal OAuth cookie Secret"
  cookie_secret="$(openssl rand -hex 16)"
  oc_cmd create secret generic coo-observe-portal-cookie -n "${PORTAL_NS}" \
    --from-literal=session_secret="${cookie_secret}" \
    --dry-run=client -o yaml | oc_cmd apply -f -
fi
label_generated secret coo-observe-portal-cookie "${PORTAL_NS}"

apply_manifest "${REPO_ROOT}/manifests/30-portal.yaml"
cluster_console="$(console_url)"
apps_domain="${cluster_console#https://console-openshift-console.}"
oc_cmd set env deployment/coo-observe-portal -n "${PORTAL_NS}" \
  "CONSOLE_URL=${cluster_console}" \
  "APPS_DOMAIN=${apps_domain}" \
  "CLUSTER_LOG_FORWARDER_NAMESPACE=${CLUSTER_LOG_FORWARDER_NAMESPACE}" \
  "CLUSTER_LOG_FORWARDER_NAME=${CLUSTER_LOG_FORWARDER_NAME}" \
  "LOKISTACK_NAMESPACE=${LOKISTACK_NAMESPACE}" \
  "LOKISTACK_NAME=${LOKISTACK_NAME}"

verify_args=()
[[ "${ENABLE_SHARED}" == true ]] && verify_args+=(--expect-shared)
[[ "${SKIP_NETWORK}" == true || "${ENABLE_SHARED}" == false ]] &&
  verify_args+=(--skip-network)
[[ "${SKIP_PERSES}" == true || "${ENABLE_SHARED}" == false ]] &&
  verify_args+=(--skip-perses)
"${SCRIPT_DIR}/verify.sh" "${verify_args[@]}"

log "Installation complete"
