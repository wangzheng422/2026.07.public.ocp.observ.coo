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
SELECTED_LOGGING_CHANNEL=""
VALIDATED_OCP_MIN_MINOR="${VALIDATED_OCP_MIN_MINOR:-20}"
VALIDATED_OCP_MAX_MINOR="${VALIDATED_OCP_MAX_MINOR:-22}"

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

validate_ocp_version() {
  local version minor
  version="$(oc_cmd get clusterversion version \
    -o jsonpath='{.status.desired.version}' 2>/dev/null || true)"
  [[ "${VALIDATED_OCP_MIN_MINOR}" =~ ^[0-9]+$ &&
    "${VALIDATED_OCP_MAX_MINOR}" =~ ^[0-9]+$ ]] ||
    die "Validated OCP minor range must contain integers"
  (( VALIDATED_OCP_MIN_MINOR <= VALIDATED_OCP_MAX_MINOR )) ||
    die "Validated OCP minor range must be in ascending order"
  if [[ ! "${version}" =~ ^4\.([0-9]+)(\.|$) ]]; then
    die "Unable to identify an OpenShift 4.x ClusterVersion (observed: ${version:-empty})"
  fi
  minor="${BASH_REMATCH[1]}"
  if (( minor >= VALIDATED_OCP_MIN_MINOR && minor <= VALIDATED_OCP_MAX_MINOR )); then
    log "OpenShift ${version} is within the validated 4.${VALIDATED_OCP_MIN_MINOR}-4.${VALIDATED_OCP_MAX_MINOR} range"
  else
    warn "OpenShift ${version} is outside the validated 4.${VALIDATED_OCP_MIN_MINOR}-4.${VALIDATED_OCP_MAX_MINOR} range; continuing with API/CRD capability checks"
  fi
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

select_logging_channel() {
  local logging_json loki_json common requested latest
  local logging_current="" loki_current="" current="" current_major current_minor
  local target_major target_minor timeout deadline announced=false
  timeout="${LOGGING_CATALOG_TIMEOUT_SECONDS:-300}"
  [[ "${timeout}" =~ ^[0-9]+$ ]] ||
    die "LOGGING_CATALOG_TIMEOUT_SECONDS must be an integer"
  deadline="$((SECONDS + timeout))"
  while true; do
    logging_json="$(oc_cmd get packagemanifest cluster-logging \
      -n openshift-marketplace -o json 2>/dev/null || true)"
    loki_json="$(oc_cmd get packagemanifest loki-operator \
      -n openshift-marketplace -o json 2>/dev/null || true)"
    common="$(comm -12 \
      <(jq -r '.status.channels[]?.name | select(test("^stable-[0-9]+\\.[0-9]+$"))' \
        <<<"${logging_json:-{}}" 2>/dev/null | sort -V) \
      <(jq -r '.status.channels[]?.name | select(test("^stable-[0-9]+\\.[0-9]+$"))' \
        <<<"${loki_json:-{}}" 2>/dev/null | sort -V))"
    [[ -n "${common}" ]] && break
    (( SECONDS < deadline )) ||
      die "Logging and Loki catalogs did not expose a common stable-X.Y channel within ${timeout}s"
    if [[ "${announced}" == false ]]; then
      log "Waiting for Logging and Loki PackageManifest channels to settle"
      announced=true
    fi
    sleep "${LOGGING_CATALOG_POLL_SECONDS:-10}"
  done
  latest="$(tail -n 1 <<<"${common}")"
  if resource_exists subscription cluster-logging "${LOGGING_NS}"; then
    logging_current="$(oc_cmd get subscription cluster-logging -n "${LOGGING_NS}" \
      -o jsonpath='{.spec.channel}')"
  fi
  if resource_exists subscription loki-operator "${LOKI_OPERATOR_NS}"; then
    loki_current="$(oc_cmd get subscription loki-operator -n "${LOKI_OPERATOR_NS}" \
      -o jsonpath='{.spec.channel}')"
  fi
  if [[ -n "${logging_current}" && -n "${loki_current}" &&
    "${logging_current}" != "${loki_current}" ]]; then
    die "Existing Logging (${logging_current}) and Loki (${loki_current}) channels differ"
  fi
  current="${logging_current:-${loki_current}}"
  requested="${LOGGING_CHANNEL:-${latest}}"
  if [[ -n "${current}" && -z "${LOGGING_CHANNEL:-}" ]] &&
    { { resource_exists subscription cluster-logging "${LOGGING_NS}" &&
        [[ "$(resource_owner subscription cluster-logging "${LOGGING_NS}")" != "${OWNER_LABEL_VALUE}" ]]; } ||
      { resource_exists subscription loki-operator "${LOKI_OPERATOR_NS}" &&
        [[ "$(resource_owner subscription loki-operator "${LOKI_OPERATOR_NS}")" != "${OWNER_LABEL_VALUE}" ]]; }; }; then
    requested="${current}"
    log "Preserving foreign Logging/Loki channel: ${current}"
  fi
  if [[ -n "${current}" && -n "${LOGGING_CHANNEL:-}" &&
    "${requested}" != "${current}" ]] &&
    { { resource_exists subscription cluster-logging "${LOGGING_NS}" &&
        [[ "$(resource_owner subscription cluster-logging "${LOGGING_NS}")" != "${OWNER_LABEL_VALUE}" ]]; } ||
      { resource_exists subscription loki-operator "${LOKI_OPERATOR_NS}" &&
        [[ "$(resource_owner subscription loki-operator "${LOKI_OPERATOR_NS}")" != "${OWNER_LABEL_VALUE}" ]]; }; }; then
    die "Foreign Logging/Loki Subscription uses ${current}; refusing explicit change to ${requested}"
  fi
  grep -Fxq "${requested}" <<<"${common}" ||
    die "LOGGING_CHANNEL=${requested} is not common to Logging and Loki; available: $(tr '\n' ' ' <<<"${common}")"
  if [[ -n "${current}" ]]; then
    [[ "${current}" =~ ^stable-([0-9]+)\.([0-9]+)$ ]] ||
      die "Existing Logging channel ${current} is not stable-X.Y"
    current_major="${BASH_REMATCH[1]}"
    current_minor="${BASH_REMATCH[2]}"
    [[ "${requested}" =~ ^stable-([0-9]+)\.([0-9]+)$ ]]
    target_major="${BASH_REMATCH[1]}"
    target_minor="${BASH_REMATCH[2]}"
    (( target_major > current_major ||
      (target_major == current_major && target_minor >= current_minor) )) ||
      die "Refusing Logging channel downgrade ${current} -> ${requested}"
    (( target_major == current_major && target_minor - current_minor <= 2 )) ||
      die "Unsupported Logging jump ${current} -> ${requested}; upgrade in supported N+2 phases"
  fi
  SELECTED_LOGGING_CHANNEL="${requested}"
  export SELECTED_LOGGING_CHANNEL
  log "Selected common Logging/Loki channel: ${SELECTED_LOGGING_CHANNEL} (catalog latest: ${latest})"
}

apply_logging_operator_manifest() {
  local file="$1" subscription="$2" namespace="$3"
  if resource_exists subscription "${subscription}" "${namespace}" &&
    [[ "$(resource_owner subscription "${subscription}" "${namespace}")" != "${OWNER_LABEL_VALUE}" ]]; then
    local existing
    existing="$(oc_cmd get subscription "${subscription}" -n "${namespace}" \
      -o jsonpath='{.spec.channel}')"
    [[ "${existing}" == "${SELECTED_LOGGING_CHANNEL}" ]] ||
      die "Foreign Subscription/${namespace}/${subscription} uses ${existing}; refusing change to ${SELECTED_LOGGING_CHANNEL}"
    log "Reusing foreign Subscription/${namespace}/${subscription} on ${existing}"
    return 0
  fi
  sed "s/__LOGGING_CHANNEL__/${SELECTED_LOGGING_CHANNEL}/g" "${file}" |
    oc_cmd apply -f -
}

replace_generated_configmap() {
  local name="$1" namespace="$2"
  shift 2
  local manifest
  manifest="$(mktemp "${TMPDIR:-/tmp}/coo-configmap.XXXXXX")"
  oc_cmd create configmap "${name}" -n "${namespace}" "$@" \
    --dry-run=client -o yaml > "${manifest}"
  if resource_exists configmap "${name}" "${namespace}"; then
    oc_cmd replace -f "${manifest}"
  else
    oc_cmd create -f "${manifest}"
  fi
  rm -f "${manifest}"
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

wait_for_resourcequota_status() {
  local namespace="$1" name="$2" timeout_seconds="${3:-120}"
  local deadline="$((SECONDS + timeout_seconds))" hard
  log "Waiting for ResourceQuota ${namespace}/${name} status"
  while true; do
    hard="$(oc_cmd get resourcequota "${name}" -n "${namespace}" \
      -o jsonpath='{.status.hard.requests\.storage}' 2>/dev/null || true)"
    [[ -n "${hard}" ]] && return 0
    (( SECONDS < deadline )) ||
      die "Timed out waiting for ResourceQuota ${namespace}/${name} status"
    sleep 2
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
