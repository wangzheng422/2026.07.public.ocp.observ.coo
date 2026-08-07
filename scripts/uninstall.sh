#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

REMOVE_NAMESPACES=false
REMOVE_OWNED_SHARED=false
REMOVE_LOG_INCLUDE=false
REMOVE_PROJECT_LOGGING=false
REMOVE_PROJECT_OPERATORS=false
CONFIRM=false

usage() {
  cat <<'USAGE'
Usage: scripts/uninstall.sh --confirm [options]

Options:
  --remove-namespaces      Delete project-owned Namespaces after cleanup.
  --remove-owned-shared    Delete only shared resources carrying this project's
                           owner label. Never deletes foreign shared resources.
  --remove-log-include     Remove the lab Namespace from ClusterLogForwarder
                           only when this installer recorded that exact delta.
  --remove-project-logging Delete the project-owned LokiStack, forwarder,
                           Logging UIPlugin, Demo object store, and credentials.
  --remove-project-operators
                           Remove only project-owned Logging/Loki subscriptions
                           and OperatorGroups. Other Operators are preserved.
  --confirm                Required acknowledgement.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --remove-namespaces) REMOVE_NAMESPACES=true ;;
    --remove-owned-shared) REMOVE_OWNED_SHARED=true ;;
    --remove-log-include) REMOVE_LOG_INCLUDE=true ;;
    --remove-project-logging) REMOVE_PROJECT_LOGGING=true ;;
    --remove-project-operators) REMOVE_PROJECT_OPERATORS=true ;;
    --confirm) CONFIRM=true ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

[[ "${CONFIRM}" == true ]] || die "Refusing uninstall without --confirm"

remove_recorded_log_include() {
  local state=coo-observe-install-state
  if ! resource_exists configmap "${state}" "${LAB_NS}"; then
    warn "No installer-owned Logging delta record; preserving ClusterLogForwarder"
    return 0
  fi
  [[ "$(resource_owner configmap "${state}" "${LAB_NS}")" == "${OWNER_LABEL_VALUE}" ]] ||
    die "ConfigMap/${state} exists without the project owner label"

  local namespace name input_name include current input_index include_index patch
  current="$(oc_cmd get configmap "${state}" -n "${LAB_NS}" -o json)"
  namespace="$(jq -r '.data.cluster_log_forwarder_namespace // empty' <<<"${current}")"
  name="$(jq -r '.data.cluster_log_forwarder_name // empty' <<<"${current}")"
  input_name="$(jq -r '.data.cluster_log_forwarder_input // empty' <<<"${current}")"
  include="$(jq -r '.data.cluster_log_forwarder_include // empty' <<<"${current}")"
  [[ -n "${namespace}" && -n "${name}" && -n "${input_name}" && "${include}" == "${LAB_NS}" ]] ||
    die "ConfigMap/${state} is incomplete; refusing shared Logging mutation"

  if ! resource_exists clusterlogforwarder "${name}" "${namespace}"; then
    warn "Recorded ClusterLogForwarder ${namespace}/${name} is absent"
    oc_cmd delete configmap "${state}" -n "${LAB_NS}" --ignore-not-found
    return 0
  fi

  current="$(oc_cmd get clusterlogforwarder "${name}" -n "${namespace}" -o json)"
  input_index="$(jq -r --arg input "${input_name}" \
    'first(.spec.inputs | to_entries[] |
      select(.value.name == $input and .value.application != null) | .key) // empty' \
    <<<"${current}")"
  [[ -n "${input_index}" ]] ||
    die "Recorded application input ${input_name} no longer exists; refusing shared mutation"
  include_index="$(jq -r --arg ns "${include}" --argjson i "${input_index}" \
    'first((.spec.inputs[$i].application.includes // []) | to_entries[] |
      select(.value == $ns or (.value.namespace? == $ns)) | .key) // empty' \
    <<<"${current}")"
  if [[ -n "${include_index}" ]]; then
    patch="$(jq -cn --arg path \
      "/spec/inputs/${input_index}/application/includes/${include_index}" \
      '[{op:"remove",path:$path}]')"
    oc_cmd patch clusterlogforwarder "${name}" -n "${namespace}" \
      --type=json -p "${patch}"
    log "Removed recorded Logging include ${include} from ${namespace}/${name}"
  else
    warn "Recorded Logging include is already absent"
  fi
  oc_cmd delete configmap "${state}" -n "${LAB_NS}" --ignore-not-found
}

delete_owned() {
  local kind="$1"
  local name="$2"
  local namespace="${3:-}"
  if ! resource_exists "${kind}" "${name}" "${namespace}"; then
    return 0
  fi
  local owner
  owner="$(resource_owner "${kind}" "${name}" "${namespace}")"
  [[ "${owner}" == "${OWNER_LABEL_VALUE}" ]] ||
    die "Refusing to delete foreign ${kind}/${name}${namespace:+ in ${namespace}}"
  if [[ -n "${namespace}" ]]; then
    oc_cmd delete "${kind}" "${name}" -n "${namespace}" --ignore-not-found
  else
    oc_cmd delete "${kind}" "${name}" --ignore-not-found
  fi
}

remove_project_logging() {
  delete_owned uiplugin logging
  delete_owned clusterlogforwarder "${PROJECT_LOG_FORWARDER_NAME}" "${LOGGING_NS}"
  delete_owned lokistack "${PROJECT_LOKISTACK_NAME}" "${LOGGING_NS}"
  delete_owned clusterrolebinding coo-observe-logging-writer
  delete_owned clusterrolebinding coo-observe-collect-application
  delete_owned serviceaccount coo-observe-collector "${LOGGING_NS}"
  delete_owned secret coo-observe-loki-s3 "${LOGGING_NS}"

  for target in \
    "job/coo-observe-minio-bucket" \
    "deployment/coo-observe-minio" \
    "service/coo-observe-minio" \
    "persistentvolumeclaim/coo-observe-minio" \
    "resourcequota/coo-observe-logging-budget" \
    "secret/coo-observe-minio-root"; do
    delete_owned "${target%%/*}" "${target#*/}" "${LOG_STORE_NS}"
  done
}

remove_project_logging_operators() {
  delete_owned subscription cluster-logging "${LOGGING_NS}"
  delete_owned operatorgroup cluster-logging "${LOGGING_NS}"
  delete_owned subscription loki-operator "${LOKI_OPERATOR_NS}"
  delete_owned operatorgroup loki-operator "${LOKI_OPERATOR_NS}"
}

remove_owned_user_workload_monitoring() {
  local namespace=openshift-monitoring
  local name=cluster-monitoring-config
  local created_by config
  resource_exists configmap "${name}" "${namespace}" || return 0
  [[ "$(resource_owner configmap "${name}" "${namespace}")" == "${OWNER_LABEL_VALUE}" ]] ||
    return 0
  created_by="$(oc_cmd get configmap "${name}" -n "${namespace}" -o json |
    jq -r '.metadata.annotations["wzh.openshift.io/created-by"] // empty')"
  config="$(oc_cmd get configmap "${name}" -n "${namespace}" \
    -o jsonpath='{.data.config\.yaml}')"
  if [[ "${created_by}" == "coo-observe-installer" &&
    "${config}" == "enableUserWorkload: true" ]]; then
    oc_cmd delete configmap "${name}" -n "${namespace}"
    log "Removed the unchanged User Workload Monitoring config created by this installer"
  else
    warn "Preserving modified or non-installer User Workload Monitoring configuration"
  fi
}

if [[ "${REMOVE_LOG_INCLUDE}" == true ]]; then
  remove_recorded_log_include
fi
if [[ "${REMOVE_PROJECT_LOGGING}" == true ]]; then
  remove_project_logging
fi

for file in \
  manifests/42-perses-lab-dashboard.yaml \
  manifests/41-perses-lab-datasource.yaml \
  manifests/28-netobserv-flowmetric.yaml \
  manifests/27-netobserv-demo.yaml \
  manifests/20-observability-extensions.yaml \
  manifests/15-log-evidence-reader.yaml \
  manifests/10-core-observability.yaml \
  manifests/12-tracing-ui.yaml; do
  oc_cmd delete -f "${REPO_ROOT}/${file}" --ignore-not-found
done

for target in \
  route/coo-observe-portal-zh \
  route/coo-observe-portal \
  service/coo-observe-portal-zh \
  service/coo-observe-portal \
  deployment/coo-observe-portal-zh \
  deployment/coo-observe-portal \
  rolebinding/coo-observe-portal-view \
  serviceaccount/coo-observe-portal; do
  delete_owned "${target%%/*}" "${target#*/}" "${PORTAL_NS}"
done
for target in \
  rolebinding/coo-observe-portal-read-lab \
  rolebinding/coo-observe-portal-monitoring-read \
  role/coo-observe-portal-monitoring-read; do
  delete_owned "${target%%/*}" "${target#*/}" "${LAB_NS}"
done

oc_cmd delete configmap coo-observe-app-source coo-network-demo-source \
  coo-observe-install-state \
  -n "${LAB_NS}" --ignore-not-found
oc_cmd delete flowcollectorslice coo-observe-lab \
  -n "${LAB_NS}" --ignore-not-found
delete_owned configmap coo-observe-portal-source "${PORTAL_NS}"
delete_owned configmap coo-observe-portal-assets "${PORTAL_NS}"
delete_owned secret coo-observe-portal-cookie "${PORTAL_NS}"
delete_owned secret coo-observe-portal-zh-cookie "${PORTAL_NS}"

if [[ "${REMOVE_OWNED_SHARED}" == true ]]; then
  remove_owned_user_workload_monitoring
  for resource in \
    uiplugin/troubleshooting-panel \
    uiplugin/distributed-tracing \
    uiplugin/monitoring \
    flowcollector/cluster; do
    kind="${resource%%/*}"
    name="${resource#*/}"
    if resource_exists "${kind}" "${name}" &&
      [[ "$(resource_owner "${kind}" "${name}")" == "${OWNER_LABEL_VALUE}" ]]; then
      oc_cmd delete "${kind}" "${name}"
    else
      warn "Preserving absent or foreign ${resource}"
    fi
  done
fi

if [[ "${REMOVE_PROJECT_OPERATORS}" == true ]]; then
  remove_project_logging_operators
fi

if [[ "${REMOVE_NAMESPACES}" == true ]]; then
  for ns in "${LAB_NS}" "${PORTAL_NS}" "${LOG_STORE_NS}" netobserv; do
    if resource_exists namespace "${ns}" &&
      [[ "$(resource_owner namespace "${ns}")" == "${OWNER_LABEL_VALUE}" ]]; then
      oc_cmd delete namespace "${ns}"
    else
      warn "Preserving absent or foreign Namespace/${ns}"
    fi
  done
fi

if [[ "${REMOVE_LOG_INCLUDE}" == false ]]; then
  warn "ClusterLogForwarder was preserved. Use --remove-log-include only when"
  warn "the installer-owned delta record should be consumed."
fi
log "Uninstall complete"
