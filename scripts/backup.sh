#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -euo pipefail
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"

OUTPUT_DIR=""

usage() {
  cat <<'USAGE'
Usage: scripts/backup.sh --output <directory>

Creates a sanitized, re-readable source backup. Secret payloads, Pods,
ReplicaSets, Events, generated Operator children, status, UIDs and
resourceVersions are excluded. Secret names/types are inventoried separately.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output) shift; OUTPUT_DIR="${1:-}" ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

[[ -n "${OUTPUT_DIR}" ]] || die "--output is required"
require_command "${OC_BIN}"
require_command jq
require_command python
oc_cmd whoami >/dev/null
resolve_logging_configuration ||
  die "Logging source discovery is ambiguous; set the documented environment variables"

mkdir -p "${OUTPUT_DIR}"

collect_namespaced() {
  local namespace="$1"
  local output="$2"
  shift 2
  local existing=()
  local resource kind name
  for resource in "$@"; do
    kind="${resource%%/*}"
    name="${resource#*/}"
    if resource_exists "${kind}" "${name}" "${namespace}"; then
      existing+=("${resource}")
    fi
  done
  if [[ ${#existing[@]} -eq 0 ]]; then
    printf '{"apiVersion":"v1","kind":"List","items":[]}\n' > "${output}"
  else
    oc_cmd get -n "${namespace}" "${existing[@]}" -o json |
      python "${SCRIPT_DIR}/sanitize-k8s-json.py" > "${output}"
  fi
}

collect_cluster() {
  local output="$1"
  shift
  local existing=()
  local resource kind name
  for resource in "$@"; do
    kind="${resource%%/*}"
    name="${resource#*/}"
    if resource_exists "${kind}" "${name}"; then
      existing+=("${resource}")
    fi
  done
  if [[ ${#existing[@]} -eq 0 ]]; then
    printf '{"apiVersion":"v1","kind":"List","items":[]}\n' > "${output}"
  else
    oc_cmd get "${existing[@]}" -o json |
      python "${SCRIPT_DIR}/sanitize-k8s-json.py" > "${output}"
  fi
}

LAB_RESOURCES=(
  resourcequota/coo-observe-budget
  limitrange/coo-observe-defaults
  configmap/coo-observe-app-source
  configmap/coo-network-demo-source
  configmap/coo-observe-install-state
  serviceaccount/coo-observe-log-reader
  role/coo-observe-portal-monitoring-read
  rolebinding/coo-observe-application-logs
  rolebinding/coo-observe-portal-monitoring-read
  rolebinding/coo-observe-portal-read-lab
  deployment/coo-observe-downstream
  service/coo-observe-downstream
  deployment/coo-observe-api
  service/coo-observe-api
  deployment/coo-observe-traffic
  deployment/coo-observe-auto
  service/coo-observe-auto
  servicemonitor/coo-observe-api
  prometheusrule/coo-observe-sli
  opentelemetrycollector/coo-observe
  instrumentation/coo-observe-head-sampling
  tempomonolithic/coo-observe
  persesdatasource/coo-observe-thanos
  persesdashboard/coo-observe-overview
  flowcollectorslice/coo-observe-lab
  userdefinednetwork/coo-observe-secondary
  deployment/coo-network-backend
  service/coo-network-backend
  deployment/coo-network-frontend
  service/coo-network-frontend
  deployment/coo-network-denied
  service/coo-network-denied
  networkpolicy/coo-network-deny-ingress
  deployment/coo-network-udn-server
  deployment/coo-network-generator
)

PORTAL_RESOURCES=(
  resourcequota/coo-observe-portal-budget
  configmap/coo-observe-portal-source
  configmap/coo-observe-portal-assets
  serviceaccount/coo-observe-portal
  rolebinding/coo-observe-portal-view
  deployment/coo-observe-portal
  service/coo-observe-portal
  route/coo-observe-portal
  deployment/coo-observe-portal-zh
  service/coo-observe-portal-zh
  route/coo-observe-portal-zh
)

CLUSTER_RESOURCES=(
  clusterrole/coo-observe-tempo-writer
  clusterrolebinding/coo-observe-tempo-writer
  uiplugin/troubleshooting-panel
  uiplugin/distributed-tracing
  uiplugin/monitoring
  flowcollector/cluster
  clusterrolebinding/coo-observe-logging-writer
  clusterrolebinding/coo-observe-collect-application
  uiplugin/logging
)

collect_cluster "${OUTPUT_DIR}/namespaces.json" \
  "namespace/${LAB_NS}" "namespace/${PORTAL_NS}" \
  "namespace/${LOG_STORE_NS}" "namespace/${LOGGING_NS}" \
  "namespace/${LOKI_OPERATOR_NS}" "namespace/netobserv"
collect_namespaced "${LAB_NS}" "${OUTPUT_DIR}/lab-source.json" "${LAB_RESOURCES[@]}"
collect_namespaced "${PORTAL_NS}" "${OUTPUT_DIR}/portal-source-raw.json" "${PORTAL_RESOURCES[@]}"
python "${SCRIPT_DIR}/sanitize-k8s-json.py" --portable \
  < "${OUTPUT_DIR}/portal-source-raw.json" > "${OUTPUT_DIR}/portal-source.json"
rm "${OUTPUT_DIR}/portal-source-raw.json"
collect_cluster "${OUTPUT_DIR}/cluster-source.json" "${CLUSTER_RESOURCES[@]}"
collect_namespaced netobserv "${OUTPUT_DIR}/netobserv-source.json" \
  flowmetric/coo-network-service-bytes
collect_namespaced "${LOG_STORE_NS}" "${OUTPUT_DIR}/demo-object-store-source.json" \
  resourcequota/coo-observe-logging-budget \
  persistentvolumeclaim/coo-observe-minio \
  deployment/coo-observe-minio \
  service/coo-observe-minio \
  job/coo-observe-minio-bucket
collect_namespaced "${LOGGING_NS}" "${OUTPUT_DIR}/logging-source.json" \
  serviceaccount/coo-observe-collector \
  lokistack/coo-observe-loki \
  clusterlogforwarder/coo-observe \
  operatorgroup/cluster-logging \
  subscription/cluster-logging
collect_namespaced "${LOKI_OPERATOR_NS}" \
  "${OUTPUT_DIR}/operator-loki-source.json" \
  operatorgroup/loki-operator \
  subscription/loki-operator

collect_namespaced openshift-cluster-observability-operator \
  "${OUTPUT_DIR}/operator-coo-source.json" \
  operatorgroup/cluster-observability-operator \
  subscription/cluster-observability-operator
collect_namespaced openshift-opentelemetry-operator \
  "${OUTPUT_DIR}/operator-otel-source.json" \
  operatorgroup/openshift-opentelemetry-operator \
  subscription/opentelemetry-product
collect_namespaced openshift-tempo-operator \
  "${OUTPUT_DIR}/operator-tempo-source.json" \
  operatorgroup/openshift-tempo-operator \
  subscription/tempo-product
collect_namespaced openshift-netobserv-operator \
  "${OUTPUT_DIR}/operator-netobserv-source.json" \
  operatorgroup/netobserv-operator \
  subscription/netobserv-operator

clf_ns="${CLUSTER_LOG_FORWARDER_NAMESPACE}"
clf_name="${CLUSTER_LOG_FORWARDER_NAME}"
if [[ -n "${clf_name}" ]] &&
  resource_exists clusterlogforwarder "${clf_name}" "${clf_ns}"; then
  oc_cmd get clusterlogforwarder "${clf_name}" -n "${clf_ns}" -o json |
    python "${SCRIPT_DIR}/sanitize-k8s-json.py" > "${OUTPUT_DIR}/shared-clusterlogforwarder.json"
fi

loki_ns="${LOKISTACK_NAMESPACE}"
loki_name="${LOKISTACK_NAME}"
if [[ -n "${loki_name}" ]] &&
  resource_exists lokistack "${loki_name}" "${loki_ns}"; then
  oc_cmd get lokistack "${loki_name}" -n "${loki_ns}" -o json |
    python "${SCRIPT_DIR}/sanitize-k8s-json.py" > "${OUTPUT_DIR}/shared-lokistack-context.json"
fi

{
  printf 'namespace\tname\ttype\towners\n'
  for ns in "${LAB_NS}" "${PORTAL_NS}" "${LOG_STORE_NS}" \
    "${LOGGING_NS}" "${LOKI_OPERATOR_NS}" netobserv; do
    resource_exists namespace "${ns}" || continue
    oc_cmd get secret -n "${ns}" -o json |
      jq -r --arg ns "${ns}" '.items[] |
        [$ns, .metadata.name, .type,
         ((.metadata.ownerReferences // []) | map(.kind + "/" + .name) | join(","))] |
        @tsv'
  done
} > "${OUTPUT_DIR}/secret-inventory.tsv"

{
  printf 'kind\tnamespace\tname\towners\n'
  for file in \
    namespaces.json lab-source.json portal-source.json \
    cluster-source.json netobserv-source.json demo-object-store-source.json \
    logging-source.json operator-loki-source.json \
    operator-coo-source.json operator-otel-source.json \
    operator-tempo-source.json operator-netobserv-source.json; do
    jq -r '.items[] |
      [.kind, (.metadata.namespace // ""), .metadata.name,
       ((.metadata.ownerReferences // []) | map(.kind + "/" + .name) | join(","))] |
      @tsv' "${OUTPUT_DIR}/${file}"
  done
} > "${OUTPUT_DIR}/inventory.tsv"

cat > "${OUTPUT_DIR}/README.md" <<'BACKUP_README'
<!-- AI-Author: Codex (OpenAI model not exposed by runtime) -->

# Sanitized live source backup

This directory contains user-managed source configuration for the COO
Observability Explorer. It intentionally excludes Secret payloads, tokens,
kubeconfigs, Pods, ReplicaSets, Events, status, UIDs, resourceVersions and
Operator-generated children.

- `namespaces.json`: experiment Namespace source metadata.
- `lab-source.json`: application, telemetry, Perses and network lab sources.
- `portal-source.json`: Portal sources with cluster-assigned Route host removed.
- `cluster-source.json`: project-owned RBAC, UIPlugin and FlowCollector sources.
- `netobserv-source.json`: project FlowMetric.
- `demo-object-store-source.json`: project MinIO deployment, service, PVC,
  bucket Job, and quota without credentials.
- `logging-source.json`: project LokiStack, ClusterLogForwarder, collector
  ServiceAccount, and Logging Operator sources.
- `operator-loki-source.json`: project Loki Operator source.
- `operator-*-source.json`: OLM OperatorGroup and Subscription source snapshots.
- `shared-clusterlogforwarder.json`: context-only full shared forwarding source.
- `shared-lokistack-context.json`: context-only shared LokiStack source.
- `secret-inventory.tsv`: Secret names/types only; no payload bytes.
- `inventory.tsv`: backed-up object index.

Use repository manifests and `scripts/install.sh` for a new installation. Do not
blindly apply either context-only shared file or cluster-scoped files to a
cluster that already has observability experiments. Logging storage and Secret
material are intentionally not portable.
BACKUP_README

(
  cd "${OUTPUT_DIR}"
  if command -v sha256sum >/dev/null 2>&1; then
    find . -type f ! -name checksums.sha256 -print0 |
      sort -z |
      xargs -0 sha256sum > checksums.sha256
  elif command -v shasum >/dev/null 2>&1; then
    find . -type f ! -name checksums.sha256 -print0 |
      sort -z |
      xargs -0 shasum -a 256 > checksums.sha256
  else
    die "Neither sha256sum nor shasum is available"
  fi
)

log "Backup written to ${OUTPUT_DIR}"
