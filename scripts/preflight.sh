#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

INSTALL_OPERATORS=false
INSTALL_DEMO_LOGGING=false
ENABLE_SHARED=false
SKIP_NETWORK=false
SKIP_PERSES=false

usage() {
  cat <<'USAGE'
Usage: scripts/preflight.sh [options]

Options:
  --install-operators       Allow missing COO, OTel, Tempo, and NetObserv CRDs.
  --install-demo-logging    Bootstrap isolated latest common Logging/Loki, and
                            Demo S3-compatible storage when no backend exists.
  --enable-shared-changes   Validate cluster-scoped UIPlugin/FlowCollector changes.
  --skip-network            Skip Network Observability prerequisites.
  --skip-perses             Skip Perses prerequisites.
  -h, --help                Show this help.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-operators) INSTALL_OPERATORS=true ;;
    --install-demo-logging) INSTALL_DEMO_LOGGING=true ;;
    --enable-shared-changes) ENABLE_SHARED=true ;;
    --skip-network) SKIP_NETWORK=true ;;
    --skip-perses) SKIP_PERSES=true ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

require_command "${OC_BIN}"
require_command jq
require_command openssl
require_command python

oc_cmd whoami >/dev/null
log "Cluster: $(oc_cmd whoami --show-server)"
log "Console: $(console_url)"
log "User: $(oc_cmd whoami)"
validate_ocp_version

if [[ "$(oc_cmd auth can-i '*' '*' --all-namespaces)" != "yes" ]]; then
  die "Cluster-admin-equivalent permissions are required"
fi

for ns in "${LAB_NS}" "${PORTAL_NS}"; do
  if resource_exists namespace "${ns}"; then
    owner="$(resource_owner namespace "${ns}")"
    [[ "${owner}" == "${OWNER_LABEL_VALUE}" ]] ||
      die "Namespace/${ns} already exists without the project owner label"
  fi
done

if resource_exists namespace "${LOG_STORE_NS}"; then
  owner="$(resource_owner namespace "${LOG_STORE_NS}")"
  [[ "${owner}" == "${OWNER_LABEL_VALUE}" ]] ||
    die "Namespace/${LOG_STORE_NS} already exists without the project owner label"
fi

assert_owned_or_absent configmap coo-observe-install-state "${LAB_NS}"

for resource in \
  "clusterrole/coo-observe-tempo-writer" \
  "clusterrolebinding/coo-observe-tempo-writer"; do
  kind="${resource%%/*}"
  name="${resource#*/}"
  assert_owned_or_absent "${kind}" "${name}"
done

required_crds=(
  opentelemetrycollectors.opentelemetry.io
  instrumentations.opentelemetry.io
  tempomonolithics.tempo.grafana.com
  uiplugins.observability.openshift.io
)
if [[ "${INSTALL_OPERATORS}" == false ]]; then
  for crd in "${required_crds[@]}"; do
    resource_exists crd "${crd}" || die "Missing CRD ${crd}; use --install-operators"
  done
fi

check_operator_namespace() {
  local namespace="$1"
  local expected_group="$2"
  local expected_subscription="$3"
  local package="$4"
  local unexpected_groups conflicting_subscription
  if ! resource_exists namespace "${namespace}"; then
    return 0
  fi

  unexpected_groups="$(oc_cmd get operatorgroup -n "${namespace}" -o json |
    jq -r --arg expected "${expected_group}" \
      '.items[].metadata.name | select(. != $expected)')"
  [[ -z "${unexpected_groups}" ]] ||
    die "Namespace/${namespace} has a foreign OperatorGroup: ${unexpected_groups}"

  conflicting_subscription="$(oc_cmd get subscription -n "${namespace}" -o json |
    jq -r --arg package "${package}" --arg expected "${expected_subscription}" \
      '.items[] | select(.spec.name == $package and .metadata.name != $expected) |
       .metadata.name')"
  [[ -z "${conflicting_subscription}" ]] ||
    die "Package ${package} already uses Subscription/${conflicting_subscription} in ${namespace}"
}

if [[ "${INSTALL_OPERATORS}" == true ]]; then
  check_operator_namespace openshift-cluster-observability-operator \
    cluster-observability-operator cluster-observability-operator \
    cluster-observability-operator
  check_operator_namespace openshift-opentelemetry-operator \
    openshift-opentelemetry-operator opentelemetry-product \
    opentelemetry-product
  check_operator_namespace openshift-tempo-operator \
    openshift-tempo-operator tempo-product tempo-product
  if [[ "${SKIP_NETWORK}" == false ]]; then
    check_operator_namespace openshift-netobserv-operator \
      netobserv-operator netobserv-operator netobserv-operator
  fi
fi

if [[ "${INSTALL_DEMO_LOGGING}" == true ]]; then
  select_logging_channel
  check_operator_namespace "${LOKI_OPERATOR_NS}" \
    loki-operator loki-operator loki-operator
  check_operator_namespace "${LOGGING_NS}" \
    cluster-logging cluster-logging cluster-logging

  for target in \
    "lokistack/${PROJECT_LOKISTACK_NAME}/${LOGGING_NS}" \
    "clusterlogforwarder/${PROJECT_LOG_FORWARDER_NAME}/${LOGGING_NS}" \
    "serviceaccount/coo-observe-collector/${LOGGING_NS}" \
    "secret/coo-observe-loki-s3/${LOGGING_NS}" \
    "secret/coo-observe-minio-root/${LOG_STORE_NS}"; do
    kind="${target%%/*}"
    rest="${target#*/}"
    name="${rest%%/*}"
    namespace="${rest#*/}"
    assert_owned_or_absent "${kind}" "${name}" "${namespace}"
  done
  for target in \
    "clusterrolebinding/coo-observe-logging-writer" \
    "clusterrolebinding/coo-observe-collect-application" \
    "uiplugin/logging"; do
    kind="${target%%/*}"
    name="${target#*/}"
    assert_owned_or_absent "${kind}" "${name}"
  done
fi

uwm_pods="$(oc_cmd get pods -n openshift-user-workload-monitoring \
  -l app.kubernetes.io/part-of=openshift-monitoring \
  --no-headers 2>/dev/null || true)"
if [[ -z "${uwm_pods}" ]]; then
  warn "User Workload Monitoring pods were not detected; metrics may remain empty"
fi

if [[ "${ENABLE_SHARED}" == true ]]; then
  if resource_exists uiplugin troubleshooting-panel; then
    plugin_type="$(oc_cmd get uiplugin troubleshooting-panel -o jsonpath='{.spec.type}')"
    [[ "${plugin_type}" == "TroubleshootingPanel" ]] ||
      die "Foreign UIPlugin/troubleshooting-panel has incompatible type ${plugin_type}"
  fi

  if resource_exists uiplugin distributed-tracing; then
    plugin_type="$(oc_cmd get uiplugin distributed-tracing -o jsonpath='{.spec.type}')"
    [[ "${plugin_type}" == "DistributedTracing" ]] ||
      die "Foreign UIPlugin/distributed-tracing has incompatible type ${plugin_type}"
  fi

  if [[ "${SKIP_PERSES}" == false ]] && resource_exists uiplugin monitoring; then
    plugin_type="$(oc_cmd get uiplugin monitoring -o jsonpath='{.spec.type}')"
    perses_enabled="$(oc_cmd get uiplugin monitoring -o jsonpath='{.spec.monitoring.perses.enabled}')"
    [[ "${plugin_type}" == "Monitoring" && "${perses_enabled}" == "true" ]] ||
      die "Existing UIPlugin/monitoring is not a Perses-enabled Monitoring plugin"
  fi

  if [[ "${SKIP_NETWORK}" == false ]] && resource_exists flowcollector cluster; then
    owner="$(resource_owner flowcollector cluster)"
    [[ "${owner}" == "${OWNER_LABEL_VALUE}" ]] ||
      die "FlowCollector/cluster already exists and is not owned by this project"
  fi
  if [[ "${SKIP_NETWORK}" == false ]] && resource_exists namespace netobserv; then
    owner="$(resource_owner namespace netobserv)"
    if [[ "${owner}" != "${OWNER_LABEL_VALUE}" ]]; then
      flowcollector_owner="$(resource_owner flowcollector cluster)"
      flowcollector_namespace="$(oc_cmd get flowcollector cluster \
        -o jsonpath='{.spec.namespace}' 2>/dev/null || true)"
      [[ "${flowcollector_owner}" == "${OWNER_LABEL_VALUE}" &&
        "${flowcollector_namespace}" == "netobserv" ]] ||
        die "Namespace/netobserv already exists and is not owned by this project"
      log "Reusing Operator-managed Namespace/netobserv for the owned FlowCollector"
    fi
  fi
fi

if [[ "${ENABLE_SHARED}" == true && "${SKIP_NETWORK}" == false && "${INSTALL_OPERATORS}" == false ]]; then
  resource_exists crd flowcollectors.flows.netobserv.io ||
    die "Missing NetObserv CRD; use --install-operators or --skip-network"
  resource_exists crd userdefinednetworks.k8s.ovn.org ||
    die "Missing UserDefinedNetwork CRD; use --skip-network on older clusters"
fi

if ! resolve_logging_configuration; then
  [[ "${ENABLE_SHARED}" == false ]] ||
    die "Logging source discovery is ambiguous; set the documented environment variables"
fi

if [[ "${INSTALL_DEMO_LOGGING}" == true ]]; then
  log "Aggregate logging will be installed and must pass live verification"
elif [[ -z "${CLUSTER_LOG_FORWARDER_NAME}" ]] ||
  ! resource_exists clusterlogforwarder "${CLUSTER_LOG_FORWARDER_NAME}" \
    "${CLUSTER_LOG_FORWARDER_NAMESPACE}"; then
  die "ClusterLogForwarder not found; use --install-demo-logging or supply an existing backend"
else
  log "ClusterLogForwarder: ${CLUSTER_LOG_FORWARDER_NAMESPACE}/${CLUSTER_LOG_FORWARDER_NAME}"
fi
if [[ "${INSTALL_DEMO_LOGGING}" == true ]]; then
  :
elif [[ -z "${LOKISTACK_NAME}" ]] ||
  ! resource_exists lokistack "${LOKISTACK_NAME}" "${LOKISTACK_NAMESPACE}"; then
  die "LokiStack not found; use --install-demo-logging or supply an existing backend"
else
  log "LokiStack: ${LOKISTACK_NAMESPACE}/${LOKISTACK_NAME}"
fi

log "Preflight passed"
