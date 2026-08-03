#!/usr/bin/env bash
# AI-Author: Codex (OpenAI model not exposed by runtime)

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OC_BIN="${OC_BIN:-oc}"
LAB_NS="${LAB_NS:-coo-observe-lab}"
PORTAL_NS="${PORTAL_NS:-coo-observe-portal}"
LOG_STORE_NS="${LOG_STORE_NS:-coo-observe-logging}"
LOGGING_NS="${LOGGING_NS:-openshift-logging}"
LOKI_OPERATOR_NS="${LOKI_OPERATOR_NS:-openshift-operators-redhat}"
PROJECT_LOKISTACK_NAME="${PROJECT_LOKISTACK_NAME:-coo-observe-loki}"
PROJECT_LOG_FORWARDER_NAME="${PROJECT_LOG_FORWARDER_NAME:-coo-observe}"
OWNER_LABEL_KEY="wzh.openshift.io/owner"
OWNER_LABEL_VALUE="coo-observe-project"

log() {
  printf '[coo-observe] %s\n' "$*"
}

warn() {
  printf '[coo-observe] WARNING: %s\n' "$*" >&2
}

die() {
  printf '[coo-observe] ERROR: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

oc_cmd() {
  "${OC_BIN}" "$@"
}

resource_exists() {
  local kind="$1"
  local name="$2"
  local namespace="${3:-}"
  if [[ -n "${namespace}" ]]; then
    oc_cmd get "${kind}" "${name}" -n "${namespace}" >/dev/null 2>&1
  else
    oc_cmd get "${kind}" "${name}" >/dev/null 2>&1
  fi
}

resource_owner() {
  local kind="$1"
  local name="$2"
  local namespace="${3:-}"
  if [[ -n "${namespace}" ]]; then
    oc_cmd get "${kind}" "${name}" -n "${namespace}" \
      -o "go-template={{index .metadata.labels \"${OWNER_LABEL_KEY}\"}}" 2>/dev/null || true
  else
    oc_cmd get "${kind}" "${name}" \
      -o "go-template={{index .metadata.labels \"${OWNER_LABEL_KEY}\"}}" 2>/dev/null || true
  fi
}

assert_owned_or_absent() {
  local kind="$1"
  local name="$2"
  local namespace="${3:-}"
  if ! resource_exists "${kind}" "${name}" "${namespace}"; then
    return 0
  fi
  local owner
  owner="$(resource_owner "${kind}" "${name}" "${namespace}")"
  if [[ "${owner}" != "${OWNER_LABEL_VALUE}" ]]; then
    die "${kind}/${name}${namespace:+ in ${namespace}} exists but is not owned by this project"
  fi
}

wait_for_crd() {
  local crd="$1"
  local timeout="${2:-600s}"
  local timeout_seconds poll_interval deadline
  case "${timeout}" in
    *s) timeout_seconds="${timeout%s}" ;;
    *m) timeout_seconds="$(( ${timeout%m} * 60 ))" ;;
    *) timeout_seconds="${timeout}" ;;
  esac
  [[ "${timeout_seconds}" =~ ^[0-9]+$ ]] ||
    die "Unsupported CRD wait timeout: ${timeout}"
  poll_interval="${CRD_POLL_INTERVAL_SECONDS:-5}"
  deadline="$((SECONDS + timeout_seconds))"

  log "Waiting for CRD ${crd} to be created"
  while ! resource_exists crd "${crd}"; do
    if (( SECONDS >= deadline )); then
      die "Timed out waiting for CRD ${crd} to be created"
    fi
    sleep "${poll_interval}"
  done

  log "Waiting for CRD ${crd} to become Established"
  oc_cmd wait --for=condition=Established "crd/${crd}" --timeout="${timeout}"
}

wait_for_service_endpoints() {
  local namespace="$1"
  local service="$2"
  local timeout="${3:-600s}"
  local timeout_seconds poll_interval deadline ready_addresses
  case "${timeout}" in
    *s) timeout_seconds="${timeout%s}" ;;
    *m) timeout_seconds="$(( ${timeout%m} * 60 ))" ;;
    *) timeout_seconds="${timeout}" ;;
  esac
  [[ "${timeout_seconds}" =~ ^[0-9]+$ ]] ||
    die "Unsupported Service endpoint wait timeout: ${timeout}"
  poll_interval="${SERVICE_POLL_INTERVAL_SECONDS:-5}"
  deadline="$((SECONDS + timeout_seconds))"

  log "Waiting for Service ${namespace}/${service} to have ready endpoints"
  while true; do
    ready_addresses="$(oc_cmd get endpoints "${service}" -n "${namespace}" \
      -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null || true)"
    [[ -n "${ready_addresses}" ]] && return 0
    if (( SECONDS >= deadline )); then
      die "Timed out waiting for Service ${namespace}/${service} endpoints"
    fi
    sleep "${poll_interval}"
  done
}

wait_for_subscription() {
  local namespace="$1"
  local name="$2"
  local timeout="${3:-900s}"
  local timeout_seconds poll_interval deadline csv phase
  case "${timeout}" in
    *s) timeout_seconds="${timeout%s}" ;;
    *m) timeout_seconds="$(( ${timeout%m} * 60 ))" ;;
    *) timeout_seconds="${timeout}" ;;
  esac
  poll_interval="${SUBSCRIPTION_POLL_INTERVAL_SECONDS:-10}"
  deadline="$((SECONDS + timeout_seconds))"

  log "Waiting for Subscription ${namespace}/${name}"
  while true; do
    csv="$(oc_cmd get subscription "${name}" -n "${namespace}" \
      -o jsonpath='{.status.installedCSV}' 2>/dev/null || true)"
    if [[ -n "${csv}" ]]; then
      phase="$(oc_cmd get csv "${csv}" -n "${namespace}" \
        -o jsonpath='{.status.phase}' 2>/dev/null || true)"
      [[ "${phase}" == "Succeeded" ]] && return 0
    fi
    if (( SECONDS >= deadline )); then
      die "Timed out waiting for Subscription ${namespace}/${name}"
    fi
    sleep "${poll_interval}"
  done
}

wait_for_ready_condition() {
  local kind="$1"
  local name="$2"
  local namespace="$3"
  local timeout="${4:-900s}"
  log "Waiting for ${kind} ${namespace}/${name} Ready"
  oc_cmd wait --for=condition=Ready "${kind}/${name}" -n "${namespace}" \
    --timeout="${timeout}"
}

wait_for_clusterrole() {
  local name="$1"
  local timeout="${2:-600s}"
  local timeout_seconds poll_interval deadline
  case "${timeout}" in
    *s) timeout_seconds="${timeout%s}" ;;
    *m) timeout_seconds="$(( ${timeout%m} * 60 ))" ;;
    *) timeout_seconds="${timeout}" ;;
  esac
  poll_interval="${CRD_POLL_INTERVAL_SECONDS:-5}"
  deadline="$((SECONDS + timeout_seconds))"
  log "Waiting for ClusterRole/${name}"
  while ! resource_exists clusterrole "${name}"; do
    if (( SECONDS >= deadline )); then
      die "Timed out waiting for ClusterRole/${name}"
    fi
    sleep "${poll_interval}"
  done
}

wait_for_resource() {
  local kind="$1"
  local name="$2"
  local namespace="${3:-}"
  local timeout="${4:-600s}"
  local timeout_seconds poll_interval deadline
  case "${timeout}" in
    *s) timeout_seconds="${timeout%s}" ;;
    *m) timeout_seconds="$(( ${timeout%m} * 60 ))" ;;
    *) timeout_seconds="${timeout}" ;;
  esac
  poll_interval="${CRD_POLL_INTERVAL_SECONDS:-5}"
  deadline="$((SECONDS + timeout_seconds))"
  log "Waiting for ${kind}/${name}${namespace:+ in ${namespace}}"
  while ! resource_exists "${kind}" "${name}" "${namespace}"; do
    if (( SECONDS >= deadline )); then
      die "Timed out waiting for ${kind}/${name}${namespace:+ in ${namespace}}"
    fi
    sleep "${poll_interval}"
  done
}

apply_manifest() {
  local file="$1"
  log "Applying ${file#${REPO_ROOT}/}"
  oc_cmd apply -f "${file}"
}

ensure_namespace_exists() {
  local namespace="$1"
  if resource_exists namespace "${namespace}"; then
    log "Reusing Namespace/${namespace} without changing its metadata"
    return 0
  fi
  log "Creating Namespace/${namespace}"
  oc_cmd create namespace "${namespace}"
}

ensure_operator_namespace() {
  local namespace="$1"
  if resource_exists namespace "${namespace}"; then
    log "Reusing Namespace/${namespace} without adopting it"
    return 0
  fi
  log "Creating operator Namespace/${namespace}"
  oc_cmd create namespace "${namespace}"
  oc_cmd label namespace "${namespace}" \
    "openshift.io/cluster-monitoring=true" --overwrite
  oc_cmd annotate namespace "${namespace}" \
    "wzh.openshift.io/created-by=coo-observe-installer" --overwrite
}

label_generated() {
  local kind="$1"
  local name="$2"
  local namespace="$3"
  oc_cmd label "${kind}" "${name}" -n "${namespace}" \
    "app.kubernetes.io/part-of=coo-observe-explorer" \
    "${OWNER_LABEL_KEY}=${OWNER_LABEL_VALUE}" --overwrite
}

console_url() {
  oc_cmd whoami --show-console
}

default_storage_class() {
  oc_cmd get storageclass -o json |
    jq -r 'first(.items[] |
      select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"] == "true" or
             .metadata.annotations["storageclass.beta.kubernetes.io/is-default-class"] == "true") |
      .metadata.name) // empty'
}

resolve_logging_configuration() {
  CLUSTER_LOG_FORWARDER_NAMESPACE="${CLUSTER_LOG_FORWARDER_NAMESPACE:-}"
  CLUSTER_LOG_FORWARDER_NAME="${CLUSTER_LOG_FORWARDER_NAME:-}"
  LOKISTACK_NAMESPACE="${LOKISTACK_NAMESPACE:-}"
  LOKISTACK_NAME="${LOKISTACK_NAME:-}"

  local source count candidate
  if [[ -n "${CLUSTER_LOG_FORWARDER_NAME}" &&
    -z "${CLUSTER_LOG_FORWARDER_NAMESPACE}" ]]; then
    warn "CLUSTER_LOG_FORWARDER_NAME also requires CLUSTER_LOG_FORWARDER_NAMESPACE"
    return 2
  fi
  if [[ -n "${LOKISTACK_NAME}" && -z "${LOKISTACK_NAMESPACE}" ]]; then
    warn "LOKISTACK_NAME also requires LOKISTACK_NAMESPACE"
    return 2
  fi

  if [[ -z "${CLUSTER_LOG_FORWARDER_NAME}" ]]; then
    if resource_exists clusterlogforwarder "${PROJECT_LOG_FORWARDER_NAME}" \
      "${LOGGING_NS}"; then
      CLUSTER_LOG_FORWARDER_NAMESPACE="${LOGGING_NS}"
      CLUSTER_LOG_FORWARDER_NAME="${PROJECT_LOG_FORWARDER_NAME}"
    fi
  fi

  if [[ -z "${CLUSTER_LOG_FORWARDER_NAME}" ]]; then
    source="$(oc_cmd get clusterlogforwarder -A -o json 2>/dev/null ||
      printf '{"items":[]}\n')"
    count="$(jq '[.items[] |
      select(any(.spec.inputs[]?; .application != null))] | length' <<<"${source}")"
    if [[ "${count}" -eq 1 ]]; then
      candidate="$(jq -r '.items[] |
        select(any(.spec.inputs[]?; .application != null)) |
        [.metadata.namespace, .metadata.name] | @tsv' <<<"${source}")"
      IFS=$'\t' read -r CLUSTER_LOG_FORWARDER_NAMESPACE \
        CLUSTER_LOG_FORWARDER_NAME <<<"${candidate}"
    elif [[ "${count}" -gt 1 ]]; then
      warn "Multiple ClusterLogForwarders have application inputs; set CLUSTER_LOG_FORWARDER_NAMESPACE and CLUSTER_LOG_FORWARDER_NAME"
      return 2
    fi
  fi

  if [[ -z "${LOKISTACK_NAME}" ]]; then
    if resource_exists lokistack "${PROJECT_LOKISTACK_NAME}" "${LOGGING_NS}"; then
      LOKISTACK_NAMESPACE="${LOGGING_NS}"
      LOKISTACK_NAME="${PROJECT_LOKISTACK_NAME}"
    fi
  fi

  if [[ -z "${LOKISTACK_NAME}" ]]; then
    source="$(oc_cmd get lokistack -A -o json 2>/dev/null ||
      printf '{"items":[]}\n')"
    count="$(jq '.items | length' <<<"${source}")"
    if [[ "${count}" -eq 1 ]]; then
      candidate="$(jq -r '.items[0] |
        [.metadata.namespace, .metadata.name] | @tsv' <<<"${source}")"
      IFS=$'\t' read -r LOKISTACK_NAMESPACE LOKISTACK_NAME <<<"${candidate}"
    elif [[ "${count}" -gt 1 ]]; then
      warn "Multiple LokiStacks found; set LOKISTACK_NAMESPACE and LOKISTACK_NAME for Portal links"
    fi
  fi

  export CLUSTER_LOG_FORWARDER_NAMESPACE CLUSTER_LOG_FORWARDER_NAME
  export LOKISTACK_NAMESPACE LOKISTACK_NAME
}
