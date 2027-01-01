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
PG_LABEL="${PG_LABEL:-app.kubernetes.io/name=postgres}"
PG_DB="${PG_DB:-}"
PG_USER="${PG_USER:-}"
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
  PG_LABEL="${PG_LABEL:-app.kubernetes.io/name=postgres}"
  PG_DB="${PG_DB:-}"
  PG_USER="${PG_USER:-}"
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
  command -v python3 >/dev/null 2>&1 || die "python3 not found"
  command -v flock >/dev/null 2>&1 || die "flock not found"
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

# Unless overridden, use the user/database the namespace's postgres pod was configured with
resolve_pg_identity() {
  local ns="$1"
  local pod="$2"
  if [[ -z "${PG_USER}" ]]; then
    PG_USER="$(kubectl -n "${ns}" exec "${pod}" -- printenv POSTGRES_USER)" \
      || die "Cannot read POSTGRES_USER from ${ns}/${pod}"
  fi
  if [[ -z "${PG_DB}" ]]; then
    PG_DB="$(kubectl -n "${ns}" exec "${pod}" -- printenv POSTGRES_DB)" \
      || die "Cannot read POSTGRES_DB from ${ns}/${pod}"
  fi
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
  local i pods
  for (( i = 0; i < 60; i++ )); do
    pods="$(kubectl -n "${ns}" get pods -l "${PG_LABEL}" -o name)"
    if [[ -z "${pods}" ]]; then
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
  echo "Restore type:" >&2
  echo "  1) dump      (logical SQL)" >&2
  echo "  2) physical (pg_basebackup tar)" >&2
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
  echo "Namespace:" >&2
  echo "  1) uat" >&2
  echo "  2) prod" >&2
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

  echo "Available ${kind} backups in s3://${BACKUP_BUCKET}/${ns}/${kind}/ :" >&2
  while IFS= read -r line; do
    [[ -n "${line}" ]] && sets+=("${line}")
  done < <(list_backup_sets "${ns}" "${kind}")

  if ((${#sets[@]} == 0)); then
    echo "  (none listed — enter path, s3:// URI, or timestamp manually)" >&2
  else
    for i in "${!sets[@]}"; do
      echo "  $((i + 1))) ${sets[$i]}" >&2
    done
  fi
  echo "Or enter: number | local path | s3://... | timestamp (YYYYMMDDTHHMMSSZ)" >&2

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

RESTORE_ARMED=0
RESTORE_NS=""
RESTORE_STATE=""
RESTORE_TMP=""
APP_WORKLOADS=(task-ui status-service task-service)

restore_exit() {
  local status=$?
  trap - EXIT
  if (( status != 0 && RESTORE_ARMED )); then
    log "Restore failed. Keeping applications stopped and automatic sync disabled; state: ${RESTORE_STATE}" >&2
    kubectl -n argocd patch application "app-${RESTORE_NS}" --type merge \
      -p '{"spec":{"syncPolicy":{"automated":null}}}' >&2 \
      || log "ERROR: could not disable Argo CD; intervene immediately" >&2
    local app
    for app in "${APP_WORKLOADS[@]}"; do
      kubectl -n "${RESTORE_NS}" scale "deployment/${app}" --replicas=0 >&2 \
        || log "ERROR: could not stop ${app}; intervene immediately" >&2
    done
  fi
  if [[ -n "${RESTORE_TMP}" && -d "${RESTORE_TMP}" ]]; then
    rm -rf -- "${RESTORE_TMP}"
  fi
  exit "${status}"
}

wait_no_app_pods() {
  local ns="$1" app="$2" pods i
  for ((i = 0; i < 60; i++)); do
    pods="$(kubectl -n "${ns}" get pods -l "app.kubernetes.io/name=${app}" -o name)"
    [[ -z "${pods}" ]] && return 0
    sleep 2
  done
  die "Timed out waiting for ${app} pods to stop"
}

prepare_maintenance() {
  local ns="$1" workload="$2" app replicas
  [[ "${ns}" == uat || "${ns}" == prod ]] \
    || die "Automated maintenance supports only uat and prod"
  RESTORE_NS="${ns}"
  umask 077
  install -d -m 0700 /var/lib/taskpulse/restore-state
  RESTORE_STATE="$(mktemp -d "/var/lib/taskpulse/restore-state/${ns}.XXXXXXXX")"
  kubectl -n argocd get application "app-${ns}" -o json > "${RESTORE_STATE}/application.json"
  python3 - "${RESTORE_STATE}/application.json" "${ns}" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    app = json.load(f)
if app.get("spec", {}).get("destination", {}).get("namespace") != sys.argv[2]:
    raise SystemExit("Argo CD application destination does not match namespace")
if app.get("operation") or (app.get("status", {}).get("operationState") or {}).get("phase") in ("Running", "Terminating"):
    raise SystemExit("Argo CD operation is in progress")
PY
  kubectl -n "${ns}" get hpa -o json | python3 -c '
import json, sys
items = json.load(sys.stdin)["items"]
names = {"postgres", "task-ui", "task-service", "status-service"}
if any(item["spec"]["scaleTargetRef"]["name"] in names for item in items):
    raise SystemExit("An HPA controls a restore workload; disable it before restoring")
'
  : > "${RESTORE_STATE}/replicas"
  for app in "${APP_WORKLOADS[@]}"; do
    replicas="$(kubectl -n "${ns}" get "deployment/${app}" -o jsonpath='{.spec.replicas}')"
    [[ "${replicas}" =~ ^[0-9]+$ ]] || die "Cannot determine replicas for ${app}"
    printf '%s\t%s\n' "${app}" "${replicas}" >> "${RESTORE_STATE}/replicas"
  done
  replicas="$(kubectl -n "${ns}" get "${workload}" -o jsonpath='{.spec.replicas}')"
  [[ "${replicas}" == 1 ]] || die "Postgres workload must have exactly one replica"
  printf '%s\t%s\n' "${workload}" "${replicas}" > "${RESTORE_STATE}/postgres"
  log "Recovery state saved in ${RESTORE_STATE}"
}

stop_applications() {
  local ns="$1" app
  RESTORE_ARMED=1
  kubectl -n argocd patch application "app-${ns}" --type merge \
    -p '{"spec":{"syncPolicy":{"automated":null}}}'
  kubectl -n argocd get application "app-${ns}" -o json | python3 -c '
import json, sys
app = json.load(sys.stdin)
if app.get("operation") or (app.get("status", {}).get("operationState") or {}).get("phase") in ("Running", "Terminating"):
    raise SystemExit("Argo CD operation is still in progress")
if app.get("spec", {}).get("syncPolicy", {}).get("automated") is not None:
    raise SystemExit("Argo CD automatic sync is still enabled")
'
  for app in "${APP_WORKLOADS[@]}"; do
    scale_workload "${ns}" "deployment/${app}" 0
  done
  for app in "${APP_WORKLOADS[@]}"; do
    wait_no_app_pods "${ns}" "${app}"
  done
}

resume_applications() {
  local ns="$1" app replicas patch
  for app in task-service status-service task-ui; do
    replicas="$(awk -F '\t' -v app="${app}" '$1 == app {print $2}' "${RESTORE_STATE}/replicas")"
    scale_workload "${ns}" "deployment/${app}" "${replicas}"
    if (( replicas > 0 )); then
      kubectl -n "${ns}" rollout status "deployment/${app}" --timeout=180s
    fi
    if [[ "${app}" == task-service ]] && (( replicas > 0 )); then
      kubectl -n "${ns}" exec deployment/task-service -- python -c \
        "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health/ready', timeout=10).read()"
    fi
  done
  patch="$(python3 - "${RESTORE_STATE}/application.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    app = json.load(f)
automated = app.get("spec", {}).get("syncPolicy", {}).get("automated")
print(json.dumps({"spec": {"syncPolicy": {"automated": automated}}}))
PY
)"
  kubectl -n argocd patch application "app-${ns}" --type merge -p "${patch}"
  RESTORE_ARMED=0
  log "Restore complete; application replicas and Argo CD sync policy restored"
}

restore_dump() {
  local ns="$1" pod="$2" file="$3" owner
  [[ "${PG_DB}" != postgres && "${PG_DB}" != template0 && "${PG_DB}" != template1 ]] \
    || die "Refusing to replace PostgreSQL system database ${PG_DB}"
  owner="$(kubectl -n "${ns}" exec -i "${pod}" -- psql -X -U "${PG_USER}" -d template1 \
    -v ON_ERROR_STOP=1 -v "db=${PG_DB}" -At <<'SQL'
SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = :'db';
SQL
)"
  [[ -n "${owner}" ]] || die "Target database ${PG_DB} does not exist"
  log "Dropping and recreating ${PG_DB}; active database connections will be terminated"
  kubectl -n "${ns}" exec -i "${pod}" -- psql -X -U "${PG_USER}" -d template1 \
    -v ON_ERROR_STOP=1 -v "db=${PG_DB}" -v "owner=${owner}" <<'SQL'
SELECT format('DROP DATABASE %I WITH (FORCE)', :'db') \gexec
SELECT format('CREATE DATABASE %I OWNER %I TEMPLATE template0', :'db', :'owner') \gexec
SQL
  gunzip -c "${file}" | kubectl -n "${ns}" exec -i "${pod}" -- \
    psql -X -U "${PG_USER}" -d "${PG_DB}" -v ON_ERROR_STOP=1 --single-transaction
  kubectl -n "${ns}" exec "${pod}" -- psql -X -U "${PG_USER}" -d "${PG_DB}" \
    -v ON_ERROR_STOP=1 -c "SELECT 1 FROM public.tasks LIMIT 0"
}

restore_physical() {
  local ns="$1" workload="$2" host_path="$3" file="$4"
  scale_workload "${ns}" "${workload}" 0
  wait_no_pods "${ns}"
  log "Clearing ${host_path}"
  find "${host_path}" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  tar --no-same-owner -xzf "${file}" -C "${host_path}"
  [[ -f "${host_path}/PG_VERSION" ]] || die "PG_VERSION missing after extract"
  chown -R "${PG_DATA_UID}:${PG_DATA_GID}" "${host_path}"
  chmod 700 "${host_path}"
  scale_workload "${ns}" "${workload}" 1
  wait_pod_ready "${ns}"
}

validate_physical_archive() {
  python3 - "$1" <<'PY'
import pathlib, sys, tarfile
with tarfile.open(sys.argv[1], "r:gz") as archive:
    for member in archive:
        path = pathlib.PurePosixPath(member.name)
        if path.is_absolute() or ".." in path.parts or not (member.isfile() or member.isdir()):
            raise SystemExit(f"Unsafe or unsupported archive member: {member.name}")
PY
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
  local kind ns src pod workload host_path="" node archive_version server_version file

  load_backup_env
  require_tools

  case "${1:-}" in
    -h|--help|help)
      usage
      exit 0
      ;;
  esac

  install -d -m 0755 /run/taskpulse
  exec 9>/run/taskpulse/db-maintenance.lock
  flock -n 9 || die "Another backup or restore is running"

  kind="$(select_kind "${1:-}")"
  ns="$(select_namespace "${2:-}")"
  [[ -n "${ns}" ]] || die "Namespace required"

  if [[ -z "${BACKUP_BUCKET}" && -z "${3:-}" ]]; then
    die "BACKUP_BUCKET is not set (configure ${BACKUP_ENV_FILE}) or pass a local path / s3:// URI"
  fi

  # Needed before select_source: a timestamp source builds the dump filename from PG_DB
  pod="$(find_postgres_pod "${ns}")" || die "No Running postgres pod in ${ns} (label ${PG_LABEL})"
  resolve_pg_identity "${ns}" "${pod}"
  [[ -n "${PG_USER}" && -n "${PG_DB}" ]] || die "PostgreSQL user and database must not be empty"

  src="$(select_source "${ns}" "${kind}" "${3:-}")"
  log "Selected source: ${src}"

  workload="$(postgres_owner "${ns}" "${pod}")" || die "Cannot determine postgres workload"
  [[ "${workload}" == deployment/postgres ]] \
    || die "Automated maintenance requires deployment/postgres"
  RESTORE_TMP="$(mktemp -d)"
  trap restore_exit EXIT
  file="${RESTORE_TMP}/backup.gz"
  download_to_tmp "${src}" "${file}"
  gzip -t "${file}" || die "Backup gzip integrity check failed"

  if [[ "${kind}" == physical ]]; then
    node="$(kubectl -n "${ns}" get pod "${pod}" -o jsonpath='{.spec.nodeName}')"
    [[ "${node}" == "$(hostname)" || "${node}" == "$(hostname -s)" ]] \
      || die "Physical restore must run on the postgres node (${node})"
    host_path="$(resolve_pgdata_host_path "${ns}" "${pod}")"
    [[ ! -L "${host_path}" ]] || die "PGDATA must not be a symbolic link"
    host_path="$(realpath -e "${host_path}")"
    [[ "$(basename "${host_path}")" == pgdata && -f "${host_path}/PG_VERSION" ]] \
      || die "Unsafe or invalid PGDATA path: ${host_path}"
    validate_physical_archive "${file}"
    tar -tzf "${file}" > "${RESTORE_TMP}/archive-list"
    if grep -Fxq 'PG_VERSION' "${RESTORE_TMP}/archive-list"; then
      archive_version="$(tar -xOzf "${file}" PG_VERSION)"
    elif grep -Fxq './PG_VERSION' "${RESTORE_TMP}/archive-list"; then
      archive_version="$(tar -xOzf "${file}" ./PG_VERSION)"
    else
      die "Physical backup does not contain a root PG_VERSION"
    fi
    server_version="$(kubectl -n "${ns}" exec "${pod}" -- postgres --version)"
    server_version="${server_version##* }"
    [[ "${archive_version}" == "${server_version%%.*}" ]] \
      || die "Physical backup and server PostgreSQL versions differ"
  fi

  prepare_maintenance "${ns}" "${workload}"
  log "Destructive restore: type=${kind} namespace=${ns} database=${PG_DB}"
  log "Source: ${src}; PostgreSQL workload: ${workload}"
  [[ -z "${host_path}" ]] || log "PGDATA to be deleted: ${host_path}"
  log "Application deployments will stop; existing database data will be replaced."
  confirm_yes
  stop_applications "${ns}"
  if [[ "${kind}" == dump ]]; then
    restore_dump "${ns}" "${pod}" "${file}"
  else
    restore_physical "${ns}" "${workload}" "${host_path}" "${file}"
    pod="$(find_postgres_pod "${ns}")" || die "No Running postgres pod after restore"
    kubectl -n "${ns}" exec "${pod}" -- psql -X -U "${PG_USER}" -d "${PG_DB}" \
      -v ON_ERROR_STOP=1 -c "SELECT 1 FROM public.tasks LIMIT 0"
  fi
  resume_applications "${ns}"
}

main "$@"
