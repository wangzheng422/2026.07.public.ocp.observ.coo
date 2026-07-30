#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

REMOVE_NAMESPACES=false
REMOVE_OWNED_SHARED=false
REMOVE_LOG_INCLUDE=false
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
  --confirm                Required acknowledgement.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --remove-namespaces) REMOVE_NAMESPACES=true ;;
    --remove-owned-shared) REMOVE_OWNED_SHARED=true ;;
    --remove-log-include) REMOVE_LOG_INCLUDE=true ;;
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
    '(.spec.inputs[$i].application.includes // []) | index($ns) // empty' \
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

for file in \
  manifests/42-perses-lab-dashboard.yaml \
  manifests/41-perses-lab-datasource.yaml \
  manifests/28-netobserv-flowmetric.yaml \
  manifests/27-netobserv-demo.yaml \
  manifests/20-observability-extensions.yaml \
  manifests/15-log-evidence-reader.yaml \
  manifests/10-core-observability.yaml \
  manifests/12-tracing-ui.yaml \
  manifests/30-portal.yaml; do
  oc_cmd delete -f "${REPO_ROOT}/${file}" --ignore-not-found
done

oc_cmd delete configmap coo-observe-app-source coo-network-demo-source \
  coo-observe-install-state \
  -n "${LAB_NS}" --ignore-not-found
oc_cmd delete flowcollectorslice coo-observe-lab \
  -n "${LAB_NS}" --ignore-not-found
oc_cmd delete configmap coo-observe-portal-source coo-observe-portal-assets \
  -n "${PORTAL_NS}" --ignore-not-found
oc_cmd delete secret coo-observe-portal-cookie \
  -n "${PORTAL_NS}" --ignore-not-found

if [[ "${REMOVE_OWNED_SHARED}" == true ]]; then
  remove_owned_user_workload_monitoring
  for resource in \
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

if [[ "${REMOVE_NAMESPACES}" == true ]]; then
  for ns in "${LAB_NS}" "${PORTAL_NS}" netobserv; do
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
