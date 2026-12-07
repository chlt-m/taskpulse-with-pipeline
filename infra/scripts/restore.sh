#!/usr/bin/env bash
# TaskPulse PostgreSQL manual restore drill (Milestone 4)
# Usage:
#   sudo bash infra/scripts/restore.sh
#   sudo bash infra/scripts/restore.sh dump uat
#   sudo bash infra/scripts/restore.sh physical prod 20260303T021500Z
#   sudo bash infra/scripts/restore.sh dump uat s3://bucket/uat/dump/.../taskpulse.sql.gz
#   sudo bash infra/scripts/restore.sh dump uat /path/to/taskpulse.sql.gz

set -euo pipefail

BACKUP_ENV_FILE="${BACKUP_ENV_FILE:-/etc/taskpulse/backup.env}"
BACKUP_BUCKET="${BACKUP_BUCKET:-}"
PG_LABEL="${PG_LABEL:-app=postgres}"
PG_DB="${PG_DB:-taskpulse}"
PG_USER="${PG_USER:-taskpulse_user}"
PG_DATA_UID="${PG_DATA_UID:-70}"
PG_DATA_GID="${PG_DATA_GID:-70}"
AWS_REGION="${AWS_REGION:-}"
KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
export KUBECONFIG

log() {
  echo "[restore] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"
}

die() {
  echo "[restore] ERROR: $*" >&2
  exit 1
}

load_backup_env() {
  if [[ -f "${BACKUP_ENV_FILE}" ]]; then
    # shellcheck disable=SC1090
    set -a
    source "${BACKUP_ENV_FILE}"
    set +a
  fi
  BACKUP_BUCKET="${BACKUP_BUCKET:-}"
  PG_LABEL="${PG_LABEL:-app=postgres}"
  PG_DB="${PG_DB:-taskpulse}"
  PG_USER="${PG_USER:-taskpulse_user}"
  PG_DATA_UID="${PG_DATA_UID:-70}"
  PG_DATA_GID="${PG_DATA_GID:-70}"
  AWS_REGION="${AWS_REGION:-}"
  KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
  export KUBECONFIG
}

require_tools() {
  command -v kubectl >/dev/null 2>&1 || die "kubectl not found"
  command -v aws >/dev/null 2>&1 || die "aws CLI not found"
  command -v gzip >/dev/null 2>&1 || die "gzip not found"
  command -v tar >/dev/null 2>&1 || die "tar not found"
}

s3_region_args() {
  if [[ -n "${AWS_REGION}" ]]; then
    printf '%s\n' "--region" "${AWS_REGION}"
  fi
}

prompt() {
  local msg="$1"
  local reply
  read -r -p "${msg}" reply
  printf '%s' "${reply}"
}

confirm_yes() {
  local answer
  answer="$(prompt "Type 'yes' to continue (destructive): ")"
  [[ "${answer}" == "yes" ]] || die "Aborted (expected 'yes')"
}

find_postgres_pod() {
  local ns="$1"
  local pod
  pod="$(kubectl -n "${ns}" get pods -l "${PG_LABEL}" \
    --field-selector=status.phase=Running \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
  [[ -n "${pod}" ]] || return 1
  printf '%s' "${pod}"
}

# Returns owner kind/name for scale (Deployment, StatefulSet, or ReplicaSet->Deployment)
postgres_owner() {
  local ns="$1"
  local pod="$2"
  local kind name rs_owner_kind rs_owner_name

  kind="$(kubectl -n "${ns}" get pod "${pod}" \
    -o jsonpath='{.metadata.ownerReferences[0].kind}' 2>/dev/null || true)"
  name="$(kubectl -n "${ns}" get pod "${pod}" \
    -o jsonpath='{.metadata.ownerReferences[0].name}' 2>/dev/null || true)"

  if [[ "${kind}" == "ReplicaSet" && -n "${name}" ]]; then
    rs_owner_kind="$(kubectl -n "${ns}" get rs "${name}" \
      -o jsonpath='{.metadata.ownerReferences[0].kind}' 2>/dev/null || true)"
    rs_owner_name="$(kubectl -n "${ns}" get rs "${name}" \
      -o jsonpath='{.metadata.ownerReferences[0].name}' 2>/dev/null || true)"
    if [[ "${rs_owner_kind}" == "Deployment" && -n "${rs_owner_name}" ]]; then
      printf 'deployment/%s' "${rs_owner_name}"
      return 0
    fi
  fi

  case "${kind}" in
    StatefulSet) printf 'statefulset/%s' "${name}" ;;
    Deployment)  printf 'deployment/%s' "${name}" ;;
    *)
      # Fallback: try common names
      if kubectl -n "${ns}" get statefulset postgres >/dev/null 2>&1; then
        printf 'statefulset/postgres'
      elif kubectl -n "${ns}" get deployment postgres >/dev/null 2>&1; then
        printf 'deployment/postgres'
      else
        return 1
      fi
      ;;
  esac
}

scale_workload() {
  local ns="$1"
  local workload="$2"
  local replicas="$3"
  log "Scale ${ns}/${workload} -> ${replicas}"
  kubectl -n "${ns}" scale "${workload}" --replicas="${replicas}"
}

wait_no_pods() {
  local ns="$1"
  local i
  for (( i = 0; i < 60; i++ )); do
    local count
    count="$(kubectl -n "${ns}" get pods -l "${PG_LABEL}" \
      --no-headers 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "${count}" == "0" ]]; then
      return 0
    fi
    sleep 2
  done
  die "Timed out waiting for postgres pods to terminate in ${ns}"
}

wait_pod_ready() {
  local ns="$1"
  log "Waiting for postgres pod Ready in ${ns}..."
  kubectl -n "${ns}" wait --for=condition=Ready pod -l "${PG_LABEL}" --timeout=180s
}

# Resolve host path for the postgres data volume (k3s local-path / hostPath)
resolve_pgdata_host_path() {
  local ns="$1"
  local pod="$2"
  local pvc pv path

  local vol_lines
  vol_lines="$(kubectl -n "${ns}" get pod "${pod}" \
    -o jsonpath='{range .spec.volumes[*]}{.name}{"\t"}{.persistentVolumeClaim.claimName}{"\n"}{end}')"
  # Prefer volume named data / pgdata, else first PVC on the pod
  pvc="$(printf '%s\n' "${vol_lines}" | awk -F'\t' '$1=="data" || $1=="pgdata" { if ($2!="") { print $2; exit } }')"
  if [[ -z "${pvc}" ]]; then
    pvc="$(printf '%s\n' "${vol_lines}" | awk -F'\t' '$2!="" { print $2; exit }')"
  fi

  [[ -n "${pvc}" ]] || die "Could not find PVC on pod ${pod}"

  pv="$(kubectl -n "${ns}" get pvc "${pvc}" -o jsonpath='{.spec.volumeName}')"
  [[ -n "${pv}" ]] || die "PVC ${pvc} has no bound PV"

  path="$(kubectl get pv "${pv}" -o jsonpath='{.spec.local.path}' 2>/dev/null || true)"
  if [[ -z "${path}" ]]; then
    path="$(kubectl get pv "${pv}" -o jsonpath='{.spec.hostPath.path}' 2>/dev/null || true)"
  fi
  [[ -n "${path}" ]] || die "PV ${pv} has no local.path or hostPath.path"

  # k3s local-path often stores PGDATA under <path>/pgdata or the mount is the data dir itself
  if [[ -d "${path}/pgdata" ]]; then
    printf '%s' "${path}/pgdata"
  elif [[ -f "${path}/PG_VERSION" || -d "${path}/base" ]]; then
    printf '%s' "${path}"
  else
    # Prefer subdirectory named after common volumeClaim names, else use path as-is
    printf '%s' "${path}"
  fi
}

list_backup_sets() {
  local ns="$1"
  local kind="$2"
  local prefix="${ns}/${kind}/"
  aws s3 ls "s3://${BACKUP_BUCKET}/${prefix}" $(s3_region_args) 2>/dev/null \
    | awk '/PRE / { print $2 }' \
    | sed 's:/$::' \
    | sort -r
}

normalize_stamp() {
  local raw="$1"
  # Accept YYYYMMDDTHHMMSSZ or YYYY-MM-DDTHH:MM:SSZ / with optional separators
  raw="${raw//[-:]/}"
  if [[ "${raw}" =~ ^[0-9]{8}T[0-9]{6}Z?$ ]]; then
    [[ "${raw}" == *Z ]] || raw="${raw}Z"
    printf '%s' "${raw}"
    return 0
  fi
  return 1
}

resolve_s3_uri() {
  local ns="$1"
  local kind="$2"
  local choice="$3"
  local stamp filename

  if [[ "${choice}" =~ ^s3:// ]]; then
    printf '%s' "${choice}"
    return 0
  fi

  if [[ -f "${choice}" ]]; then
    printf 'file://%s' "$(readlink -f "${choice}" 2>/dev/null || realpath "${choice}" 2>/dev/null || echo "${choice}")"
    return 0
  fi

  if stamp="$(normalize_stamp "${choice}")"; then
    if [[ "${kind}" == "dump" ]]; then
      filename="${PG_DB}.sql.gz"
    else
      filename="base.tar.gz"
    fi
    printf 's3://%s/%s/%s/%s/%s' "${BACKUP_BUCKET}" "${ns}" "${kind}" "${stamp}" "${filename}"
    return 0
  fi

  die "Cannot resolve backup source: ${choice}"
}

download_to_tmp() {
  local src="$1"
  local dest="$2"
  if [[ "${src}" == file://* ]]; then
    cp -f "${src#file://}" "${dest}"
  else
    aws s3 cp "${src}" "${dest}" $(s3_region_args)
  fi
}

select_kind() {
  local arg="${1:-}"
  if [[ "${arg}" == "dump" || "${arg}" == "physical" ]]; then
    printf '%s' "${arg}"
    return 0
  fi
  echo "Restore type:"
  echo "  1) dump      (logical SQL)"
  echo "  2) physical (pg_basebackup tar)"
  local c
  c="$(prompt "Choose [1/2]: ")"
  case "${c}" in
    1|dump) printf 'dump' ;;
    2|physical) printf 'physical' ;;
    *) die "Invalid type: ${c}" ;;
  esac
}

select_namespace() {
  local arg="${1:-}"
  if [[ -n "${arg}" ]]; then
    printf '%s' "${arg}"
    return 0
  fi
  echo "Namespace:"
  echo "  1) uat"
  echo "  2) prod"
  local c
  c="$(prompt "Choose [1/2] or type name: ")"
  case "${c}" in
    1) printf 'uat' ;;
    2) printf 'prod' ;;
    *) printf '%s' "${c}" ;;
  esac
}

select_source() {
  local ns="$1"
  local kind="$2"
  local arg="${3:-}"
  local sets=()
  local line i

  if [[ -n "${arg}" ]]; then
    resolve_s3_uri "${ns}" "${kind}" "${arg}"
    return 0
  fi

  [[ -n "${BACKUP_BUCKET}" ]] || die "BACKUP_BUCKET is not set"

  echo "Available ${kind} backups in s3://${BACKUP_BUCKET}/${ns}/${kind}/ :"
  while IFS= read -r line; do
    [[ -n "${line}" ]] && sets+=("${line}")
  done < <(list_backup_sets "${ns}" "${kind}")

  if ((${#sets[@]} == 0)); then
    echo "  (none listed — enter path, s3:// URI, or timestamp manually)"
  else
    for i in "${!sets[@]}"; do
      echo "  $((i + 1))) ${sets[$i]}"
    done
  fi
  echo "Or enter: number | local path | s3://... | timestamp (YYYYMMDDTHHMMSSZ)"

  local choice
  choice="$(prompt "Select: ")"
  [[ -n "${choice}" ]] || die "Empty selection"

  if [[ "${choice}" =~ ^[0-9]+$ ]]; then
    local idx=$((choice - 1))
    (( idx >= 0 && idx < ${#sets[@]} )) || die "Index out of range"
    resolve_s3_uri "${ns}" "${kind}" "${sets[$idx]}"
    return 0
  fi

  resolve_s3_uri "${ns}" "${kind}" "${choice}"
}

restore_dump() {
  local ns="$1"
  local src="$2"
  local pod tmp_dir local_file

  pod="$(find_postgres_pod "${ns}")" || die "No Running postgres pod in ${ns} (label ${PG_LABEL})"
  tmp_dir="$(mktemp -d)"
  local_file="${tmp_dir}/restore.sql.gz"

  log "Download ${src}"
  download_to_tmp "${src}" "${local_file}"

  echo
  log "About to restore DUMP into ${ns}/${pod} database=${PG_DB}"
  log "Source: ${src}"
  confirm_yes

  log "Streaming SQL into psql..."
  gunzip -c "${local_file}" | kubectl -n "${ns}" exec -i "${pod}" -- \
    psql -U "${PG_USER}" -d "${PG_DB}" -v ON_ERROR_STOP=1

  rm -rf "${tmp_dir}"
  log "Dump restore complete"
}

restore_physical() {
  local ns="$1"
  local src="$2"
  local pod workload host_path tmp_dir local_file

  # Need pod briefly to discover owner + volume path, then scale down
  pod="$(find_postgres_pod "${ns}")" || die "No Running postgres pod in ${ns} (label ${PG_LABEL})"
  workload="$(postgres_owner "${ns}" "${pod}")" || die "Could not resolve Deployment/StatefulSet for ${pod}"
  host_path="$(resolve_pgdata_host_path "${ns}" "${pod}")"
  [[ -d "${host_path}" ]] || die "Host PGDATA path does not exist: ${host_path}"

  tmp_dir="$(mktemp -d)"
  local_file="${tmp_dir}/base.tar.gz"

  log "Download ${src}"
  download_to_tmp "${src}" "${local_file}"

  echo
  log "About to restore PHYSICAL backup into ${ns}"
  log "  Workload:  ${workload}"
  log "  Host path: ${host_path}"
  log "  Source:    ${src}"
  log "This stops postgres, wipes PGDATA, and extracts the tar."
  confirm_yes

  scale_workload "${ns}" "${workload}" 0
  wait_no_pods "${ns}"

  log "Clearing ${host_path}"
  find "${host_path}" -mindepth 1 -maxdepth 1 -exec rm -rf {} +

  log "Extracting base backup into ${host_path}"
  # pg_basebackup -Ft -z produces gzipped tar of PGDATA contents
  tar -xzf "${local_file}" -C "${host_path}"

  # Some basebackup tars nest a single top-level dir; flatten if needed
  if [[ ! -f "${host_path}/PG_VERSION" ]]; then
    local nested
    nested="$(find "${host_path}" -mindepth 1 -maxdepth 1 -type d | head -n 1 || true)"
    if [[ -n "${nested}" && -f "${nested}/PG_VERSION" ]]; then
      log "Flattening nested directory $(basename "${nested}")"
      shopt -s dotglob
      mv "${nested}"/* "${host_path}/"
      shopt -u dotglob
      rmdir "${nested}" 2>/dev/null || rm -rf "${nested}"
    fi
  fi

  [[ -f "${host_path}/PG_VERSION" ]] || die "PG_VERSION missing after extract — bad archive?"

  chown -R "${PG_DATA_UID}:${PG_DATA_GID}" "${host_path}"
  chmod 700 "${host_path}"

  rm -rf "${tmp_dir}"

  scale_workload "${ns}" "${workload}" 1
  wait_pod_ready "${ns}"
  log "Physical restore complete"
}

usage() {
  cat <<EOF
Usage: $0 [dump|physical] [namespace] [source]

  Interactive when args omitted.
  source = list index | local path | s3://URI | timestamp (physical/dump folder name)

Examples:
  $0
  $0 dump uat
  $0 physical prod 20260303T021500Z
  $0 dump uat /tmp/taskpulse.sql.gz
EOF
}

main() {
  local kind ns src

  load_backup_env
  require_tools

  case "${1:-}" in
    -h|--help|help)
      usage
      exit 0
      ;;
  esac

  kind="$(select_kind "${1:-}")"
  ns="$(select_namespace "${2:-}")"
  [[ -n "${ns}" ]] || die "Namespace required"

  if [[ -z "${BACKUP_BUCKET}" && -z "${3:-}" ]]; then
    die "BACKUP_BUCKET is not set (configure ${BACKUP_ENV_FILE}) or pass a local path / s3:// URI"
  fi

  src="$(select_source "${ns}" "${kind}" "${3:-}")"
  log "Selected source: ${src}"

  case "${kind}" in
    dump)     restore_dump "${ns}" "${src}" ;;
    physical) restore_physical "${ns}" "${src}" ;;
    *)        die "Unknown kind: ${kind}" ;;
  esac
}

main "$@"
