#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

INSTALL_OPERATORS=false
INSTALL_DEMO_LOGGING=false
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
  --install-demo-logging    Install the latest common Logging/Loki channel,
                            isolated LokiStack, and Demo
                            S3-compatible storage with generated credentials.
  --enable-shared-changes   Enable tracing/Perses UIPlugins, FlowCollector, and
                            additive ClusterLogForwarder namespace inclusion.
  --skip-network            Skip Network Observability.
  --skip-perses             Skip Perses.
  --plan                    Run preflight and print phases without mutation.
  -h, --help                Show this help.

Recommended full installation on a clean cluster:
  scripts/install.sh --install-operators --install-demo-logging --enable-shared-changes
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-operators) INSTALL_OPERATORS=true ;;
    --install-demo-logging) INSTALL_DEMO_LOGGING=true ;;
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
[[ "${INSTALL_DEMO_LOGGING}" == true ]] && preflight_args+=(--install-demo-logging)
[[ "${ENABLE_SHARED}" == true ]] && preflight_args+=(--enable-shared-changes)
[[ "${SKIP_NETWORK}" == true ]] && preflight_args+=(--skip-network)
[[ "${SKIP_PERSES}" == true ]] && preflight_args+=(--skip-perses)
"${SCRIPT_DIR}/preflight.sh" "${preflight_args[@]}"

if [[ "${PLAN_ONLY}" == true ]]; then
  cat <<PLAN
[coo-observe] Plan only; no resources changed.
1. Optional Operator bootstrap: ${INSTALL_OPERATORS}
2. Complete aggregate Logging stack: ${INSTALL_DEMO_LOGGING}
3. Namespaces, quotas, generated source ConfigMaps
4. Tempo/OTel RBAC, core workloads, UWM metrics and alerts
5. Shared troubleshooting/tracing/logging changes: ${ENABLE_SHARED}
6. Network Observability: $([[ "${SKIP_NETWORK}" == true ]] && echo skipped || echo requested)
7. Perses: $([[ "${SKIP_PERSES}" == true ]] && echo skipped || echo requested)
8. OAuth Portal with fresh cookie Secret and dynamic Console/apps domain
9. Rollout and real signal verification
PLAN
  exit 0
fi

install_demo_logging() {
  select_logging_channel
  ensure_operator_namespace "${LOKI_OPERATOR_NS}"
  ensure_operator_namespace "${LOGGING_NS}"
  apply_logging_operator_manifest "${REPO_ROOT}/manifests/06-loki-operator.yaml" \
    loki-operator "${LOKI_OPERATOR_NS}"
  apply_logging_operator_manifest "${REPO_ROOT}/manifests/09-logging-operator.yaml" \
    cluster-logging "${LOGGING_NS}"
  wait_for_subscription "${LOKI_OPERATOR_NS}" loki-operator 900s
  wait_for_subscription "${LOGGING_NS}" cluster-logging 900s
  wait_for_crd lokistacks.loki.grafana.com 900s

  ensure_namespace_exists "${LOG_STORE_NS}"
  apply_manifest "${REPO_ROOT}/manifests/07-demo-object-store-quota.yaml"
  wait_for_resourcequota_status "${LOG_STORE_NS}" \
    coo-observe-logging-budget 120

  if ! resource_exists secret coo-observe-minio-root "${LOG_STORE_NS}"; then
    log "Generating Demo object-store credentials"
    local root_password
    root_password="$(openssl rand -hex 24)"
    oc_cmd create secret generic coo-observe-minio-root \
      -n "${LOG_STORE_NS}" \
      --from-literal=root_user=cooobserve \
      --from-literal=root_password="${root_password}"
  fi
  label_generated secret coo-observe-minio-root "${LOG_STORE_NS}"

  if resource_exists job coo-observe-minio-bucket "${LOG_STORE_NS}"; then
    local bucket_complete
    bucket_complete="$(oc_cmd get job coo-observe-minio-bucket \
      -n "${LOG_STORE_NS}" -o jsonpath='{.status.succeeded}' 2>/dev/null || true)"
    if [[ "${bucket_complete}" != "1" ]]; then
      local bucket_owner
      bucket_owner="$(resource_owner job coo-observe-minio-bucket "${LOG_STORE_NS}")"
      [[ "${bucket_owner}" == "${OWNER_LABEL_VALUE}" ]] ||
        die "Refusing to replace foreign Job/${LOG_STORE_NS}/coo-observe-minio-bucket"
      log "Replacing incomplete Demo object-store bucket Job"
      oc_cmd delete job coo-observe-minio-bucket -n "${LOG_STORE_NS}"
    fi
  fi

  apply_manifest "${REPO_ROOT}/manifests/07-demo-object-store.yaml"
  oc_cmd rollout status deployment/coo-observe-minio \
    -n "${LOG_STORE_NS}" --timeout=600s
  oc_cmd wait --for=condition=Complete job/coo-observe-minio-bucket \
    -n "${LOG_STORE_NS}" --timeout=600s

  local object_store_user object_store_password
  object_store_user="$(oc_cmd get secret coo-observe-minio-root \
    -n "${LOG_STORE_NS}" -o json |
    python -c 'import base64,json,sys; print(base64.b64decode(json.load(sys.stdin)["data"]["root_user"]).decode())')"
  object_store_password="$(oc_cmd get secret coo-observe-minio-root \
    -n "${LOG_STORE_NS}" -o json |
    python -c 'import base64,json,sys; print(base64.b64decode(json.load(sys.stdin)["data"]["root_password"]).decode())')"

  if ! resource_exists secret coo-observe-loki-s3 "${LOGGING_NS}"; then
    log "Creating LokiStack object-store Secret without exposing credentials"
    oc_cmd create secret generic coo-observe-loki-s3 -n "${LOGGING_NS}" \
      --from-literal=bucketnames=coo-observe-loki \
      --from-literal=endpoint="http://coo-observe-minio.${LOG_STORE_NS}.svc:9000" \
      --from-literal=access_key_id="${object_store_user}" \
      --from-literal=access_key_secret="${object_store_password}" \
      --from-literal=forcepathstyle=true
  fi
  label_generated secret coo-observe-loki-s3 "${LOGGING_NS}"
  unset object_store_user object_store_password

  local storage_class
  storage_class="${LOKI_STORAGE_CLASS:-$(default_storage_class)}"
  [[ -n "${storage_class}" ]] ||
    die "No default StorageClass; set LOKI_STORAGE_CLASS explicitly"
  resource_exists storageclass "${storage_class}" ||
    die "LOKI_STORAGE_CLASS ${storage_class} does not exist"
  log "Applying LokiStack with StorageClass ${storage_class}"
  python -c \
    'import pathlib,sys; print(pathlib.Path(sys.argv[1]).read_text().replace("__LOKI_STORAGE_CLASS__", sys.argv[2]))' \
    "${REPO_ROOT}/manifests/08-lokistack.yaml" "${storage_class}" |
    oc_cmd apply -f -
  wait_for_ready_condition lokistack "${PROJECT_LOKISTACK_NAME}" \
    "${LOGGING_NS}" 900s

  wait_for_crd clusterlogforwarders.observability.openshift.io 900s
  wait_for_clusterrole logging-collector-logs-writer 600s
  wait_for_clusterrole collect-application-logs 600s

  apply_manifest "${REPO_ROOT}/manifests/11-logging-pipeline.yaml"
  wait_for_ready_condition clusterlogforwarder \
    "${PROJECT_LOG_FORWARDER_NAME}" "${LOGGING_NS}" 600s

  CLUSTER_LOG_FORWARDER_NAMESPACE="${LOGGING_NS}"
  CLUSTER_LOG_FORWARDER_NAME="${PROJECT_LOG_FORWARDER_NAME}"
  LOKISTACK_NAMESPACE="${LOGGING_NS}"
  LOKISTACK_NAME="${PROJECT_LOKISTACK_NAME}"
  export CLUSTER_LOG_FORWARDER_NAMESPACE CLUSTER_LOG_FORWARDER_NAME
  export LOKISTACK_NAMESPACE LOKISTACK_NAME
}

resolve_logging_configuration ||
  die "Logging source discovery is ambiguous; set the documented environment variables"

if [[ "${INSTALL_OPERATORS}" == true ]]; then
  ensure_namespace_exists openshift-cluster-observability-operator
  ensure_namespace_exists openshift-opentelemetry-operator
  ensure_namespace_exists openshift-tempo-operator
  apply_manifest "${REPO_ROOT}/manifests/05-core-operators.yaml"
  wait_for_subscription openshift-cluster-observability-operator \
    cluster-observability-operator 900s
  wait_for_crd uiplugins.observability.openshift.io 900s
  wait_for_crd opentelemetrycollectors.opentelemetry.io 900s
  wait_for_crd instrumentations.opentelemetry.io 900s
  wait_for_crd tempomonolithics.tempo.grafana.com 900s
fi

if [[ "${INSTALL_DEMO_LOGGING}" == true ]]; then
  install_demo_logging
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
  local forwarder_owner
  forwarder_owner="$(resource_owner clusterlogforwarder "${name}" "${namespace}")"
  if [[ "${forwarder_owner}" == "${OWNER_LABEL_VALUE}" &&
    "${namespace}/${name}" == "${LOGGING_NS}/${PROJECT_LOG_FORWARDER_NAME}" ]]; then
    log "Project ClusterLogForwarder already selects ${LAB_NS}; no shared patch is required"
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
      'any((.spec.inputs[$i].application.includes // [])[];
        . == $ns or (.namespace? == $ns))')"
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
      --arg value "${LAB_NS}" \
      '[{op:"add",path:$path,value:{namespace:$value}}]')"
  else
    patch="$(jq -cn --arg path "/spec/inputs/${input_index}/application/includes" \
      --arg value "${LAB_NS}" \
      '[{op:"add",path:$path,value:[{namespace:$value}]}]')"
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
  apply_shared_uiplugin troubleshooting-panel \
    "${REPO_ROOT}/manifests/14-troubleshooting-uiplugin.yaml"
  oc_cmd wait --for=condition=Available uiplugin/troubleshooting-panel \
    --timeout=600s
  oc_cmd rollout status deployment/korrel8r \
    -n openshift-cluster-observability-operator --timeout=600s
  oc_cmd rollout status deployment/troubleshooting-panel \
    -n openshift-cluster-observability-operator --timeout=600s
  wait_for_service_endpoints openshift-cluster-observability-operator \
    korrel8r 600s
  wait_for_service_endpoints openshift-cluster-observability-operator \
    troubleshooting-panel 600s
  wait_for_resource consoleplugin troubleshooting-panel-console-plugin "" 600s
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
    if resource_exists namespace netobserv &&
      [[ "$(resource_owner namespace netobserv)" != "${OWNER_LABEL_VALUE}" ]]; then
      log "Preserving Operator-managed Namespace/netobserv metadata"
      python -c \
        'import pathlib,sys; print(pathlib.Path(sys.argv[1]).read_text().split("\n---\n", 1)[1])' \
        "${REPO_ROOT}/manifests/26-netobserv-flow.yaml" |
        oc_cmd apply -f -
    else
      apply_manifest "${REPO_ROOT}/manifests/26-netobserv-flow.yaml"
    fi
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

[[ "${PORTAL_NS}" == "coo-observe-portal" ]] ||
  die "PORTAL_NS override is unsupported because Portal manifests use coo-observe-portal"
for target in \
  configmap/coo-observe-portal-source \
  configmap/coo-observe-portal-assets \
  secret/coo-observe-portal-cookie \
  secret/coo-observe-portal-zh-cookie \
  deployment/coo-observe-portal \
  deployment/coo-observe-portal-zh \
  service/coo-observe-portal \
  service/coo-observe-portal-zh \
  route/coo-observe-portal \
  route/coo-observe-portal-zh; do
  assert_owned_or_absent "${target%%/*}" "${target#*/}" "${PORTAL_NS}"
done

log "Creating English and Chinese Portal source and asset ConfigMaps"
replace_generated_configmap coo-observe-portal-source "${PORTAL_NS}" \
  --from-file=server.py="${REPO_ROOT}/portal/server.py" \
  --from-file=localization.py="${REPO_ROOT}/portal/localization.py"
label_generated configmap coo-observe-portal-source "${PORTAL_NS}"

replace_generated_configmap coo-observe-portal-assets "${PORTAL_NS}" \
  --from-file="${REPO_ROOT}/portal/assets"
label_generated configmap coo-observe-portal-assets "${PORTAL_NS}"

if ! resource_exists secret coo-observe-portal-cookie "${PORTAL_NS}"; then
  log "Generating a fresh Portal OAuth cookie Secret"
  cookie_secret="$(openssl rand -hex 16)"
  oc_cmd create secret generic coo-observe-portal-cookie -n "${PORTAL_NS}" \
    --from-literal=session_secret="${cookie_secret}" \
    --dry-run=client -o yaml | oc_cmd apply -f -
fi
label_generated secret coo-observe-portal-cookie "${PORTAL_NS}"

if ! resource_exists secret coo-observe-portal-zh-cookie "${PORTAL_NS}"; then
  log "Generating a fresh Chinese Portal OAuth cookie Secret"
  zh_cookie_secret="$(openssl rand -hex 16)"
  oc_cmd create secret generic coo-observe-portal-zh-cookie -n "${PORTAL_NS}" \
    --from-literal=session_secret="${zh_cookie_secret}" \
    --dry-run=client -o yaml | oc_cmd apply -f -
fi
label_generated secret coo-observe-portal-zh-cookie "${PORTAL_NS}"

apply_manifest "${REPO_ROOT}/manifests/30-portal.yaml"
cluster_console="$(console_url)"
apps_domain="${cluster_console#https://console-openshift-console.}"
troubleshooting_panel_ready=false
if [[ "${ENABLE_SHARED}" == true ]] &&
  resource_exists uiplugin troubleshooting-panel &&
  resource_exists consoleplugin troubleshooting-panel-console-plugin; then
  troubleshooting_panel_ready=true
fi
oc_cmd set env deployment/coo-observe-portal -n "${PORTAL_NS}" \
  "CONSOLE_URL=${cluster_console}" \
  "APPS_DOMAIN=${apps_domain}" \
  "CLUSTER_LOG_FORWARDER_NAMESPACE=${CLUSTER_LOG_FORWARDER_NAMESPACE}" \
  "CLUSTER_LOG_FORWARDER_NAME=${CLUSTER_LOG_FORWARDER_NAME}" \
  "LOKISTACK_NAMESPACE=${LOKISTACK_NAMESPACE}" \
  "LOKISTACK_NAME=${LOKISTACK_NAME}" \
  "TROUBLESHOOTING_PANEL_READY=${troubleshooting_panel_ready}" \
  "PORTAL_LOCALE=en"
oc_cmd set env deployment/coo-observe-portal-zh -n "${PORTAL_NS}" \
  "CONSOLE_URL=${cluster_console}" \
  "APPS_DOMAIN=${apps_domain}" \
  "CLUSTER_LOG_FORWARDER_NAMESPACE=${CLUSTER_LOG_FORWARDER_NAMESPACE}" \
  "CLUSTER_LOG_FORWARDER_NAME=${CLUSTER_LOG_FORWARDER_NAME}" \
  "LOKISTACK_NAMESPACE=${LOKISTACK_NAMESPACE}" \
  "LOKISTACK_NAME=${LOKISTACK_NAME}" \
  "TROUBLESHOOTING_PANEL_READY=${troubleshooting_panel_ready}" \
  "PORTAL_LOCALE=zh"

oc_cmd rollout restart deployment/coo-observe-portal \
  deployment/coo-observe-portal-zh -n "${PORTAL_NS}"

verify_args=()
[[ "${ENABLE_SHARED}" == true ]] && verify_args+=(--expect-shared)
[[ "${ENABLE_SHARED}" == true ]] && verify_args+=(--expect-logging)
[[ "${SKIP_NETWORK}" == true || "${ENABLE_SHARED}" == false ]] &&
  verify_args+=(--skip-network)
[[ "${SKIP_PERSES}" == true || "${ENABLE_SHARED}" == false ]] &&
  verify_args+=(--skip-perses)
"${SCRIPT_DIR}/verify.sh" "${verify_args[@]}"

log "Installation complete"
