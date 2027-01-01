#!/usr/bin/env bash
# TaskPulse PostgreSQL backup -> Amazon S3 (Milestone 4)
# Modes: physical (pg_basebackup, keep 3) | dump (pg_dump, keep 7) | install-cron
# Usage:
#   sudo bash infra/scripts/backup.sh physical [uat|prod]
#   sudo bash infra/scripts/backup.sh dump [uat|prod]
#   sudo bash infra/scripts/backup.sh all [uat|prod]
#   sudo bash infra/scripts/backup.sh install-cron

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_ENV_FILE="${BACKUP_ENV_FILE:-/etc/taskpulse/backup.env}"
CRON_SRC="${SCRIPT_DIR}/taskpulse-backup.cron"
CRON_DST="/etc/cron.d/taskpulse-backup"

# Defaults (override via env or /etc/taskpulse/backup.env)
BACKUP_BUCKET="${BACKUP_BUCKET:-}"
PG_LABEL="${PG_LABEL:-app.kubernetes.io/name=postgres}"
PG_DB="${PG_DB:-}"
PG_USER="${PG_USER:-}"
PHYSICAL_KEEP="${PHYSICAL_KEEP:-3}"
DUMP_KEEP="${DUMP_KEEP:-7}"
NAMESPACES_DEFAULT=("uat" "prod")
AWS_REGION="${AWS_REGION:-}"
KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
export KUBECONFIG

log() {
  echo "[backup] $(date -u +%Y-%m-%dT%H:%M:%SZ) $*"
}

die() {
  echo "[backup] ERROR: $*" >&2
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
  PHYSICAL_KEEP="${PHYSICAL_KEEP:-3}"
  DUMP_KEEP="${DUMP_KEEP:-7}"
  AWS_REGION="${AWS_REGION:-}"
  KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
  export KUBECONFIG
}

require_tools() {
  command -v kubectl >/dev/null 2>&1 || die "kubectl not found"
  command -v aws >/dev/null 2>&1 || die "aws CLI not found"
  command -v gzip >/dev/null 2>&1 || die "gzip not found"
  command -v flock >/dev/null 2>&1 || die "flock not found"
}

require_bucket() {
  [[ -n "${BACKUP_BUCKET}" ]] || die "BACKUP_BUCKET is not set (put it in ${BACKUP_ENV_FILE})"
}

s3_cp_args() {
  if [[ -n "${AWS_REGION}" ]]; then
    echo "--region" "${AWS_REGION}"
  fi
}

find_postgres_pod() {
  local ns="$1"
  local pod
  pod="$(kubectl -n "${ns}" get pods -l "${PG_LABEL}" \
    --field-selector=status.phase=Running \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
  if [[ -z "${pod}" ]]; then
    return 1
  fi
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

timestamp_utc() {
  date -u +%Y%m%dT%H%M%SZ
}

# List backup "set" prefixes under s3://bucket/ns/kind/ (one timestamp folder each)
list_backup_sets() {
  local ns="$1"
  local kind="$2"
  local prefix="${ns}/${kind}/"
  # aws s3 ls returns PRE lines for "directories"
  aws s3 ls "s3://${BACKUP_BUCKET}/${prefix}" $(s3_cp_args) 2>/dev/null \
    | awk '/PRE / { print $2 }' \
    | sed 's:/$::' \
    | sort
}

prune_backups() {
  local ns="$1"
  local kind="$2"
  local keep="$3"
  local sets=()
  local line

  while IFS= read -r line; do
    [[ -n "${line}" ]] && sets+=("${line}")
  done < <(list_backup_sets "${ns}" "${kind}")

  local total="${#sets[@]}"
  if (( total <= keep )); then
    log "Prune ${kind}/${ns}: ${total} set(s), keep ${keep} — nothing to delete"
    return 0
  fi

  local to_delete=$(( total - keep ))
  local i
  for (( i = 0; i < to_delete; i++ )); do
    local stamp="${sets[$i]}"
    local uri="s3://${BACKUP_BUCKET}/${ns}/${kind}/${stamp}/"
    log "Prune deleting ${uri}"
    aws s3 rm "${uri}" --recursive $(s3_cp_args)
  done
  log "Prune ${kind}/${ns}: removed ${to_delete}, kept ${keep}"
}

backup_dump() {
  local ns="$1"
  local pod stamp local_file s3_uri tmp_dir

  require_bucket
  pod="$(find_postgres_pod "${ns}")" || {
    log "Skip dump for namespace '${ns}': no Running pod matching ${PG_LABEL}"
    return 0
  }
  local PG_USER="${PG_USER}" PG_DB="${PG_DB}"
  resolve_pg_identity "${ns}" "${pod}"

  stamp="$(timestamp_utc)"
  tmp_dir="$(mktemp -d)"
  local_file="${tmp_dir}/${PG_DB}.sql.gz"
  s3_uri="s3://${BACKUP_BUCKET}/${ns}/dump/${stamp}/${PG_DB}.sql.gz"

  log "Dump backup ns=${ns} pod=${pod} -> ${s3_uri}"
  # Socket auth inside container (trust); no password needed for cron.
  if ! kubectl -n "${ns}" exec "${pod}" -- \
    pg_dump -U "${PG_USER}" -d "${PG_DB}" --no-owner --no-acl \
    | gzip -c > "${local_file}"; then
    rm -rf "${tmp_dir}"
    die "pg_dump failed for ns=${ns}"
  fi

  aws s3 cp "${local_file}" "${s3_uri}" $(s3_cp_args)
  rm -rf "${tmp_dir}"
  log "Dump upload OK: ${s3_uri}"
  prune_backups "${ns}" "dump" "${DUMP_KEEP}"
}

backup_physical() {
  local ns="$1"
  local pod stamp local_file s3_uri tmp_dir

  require_bucket
  pod="$(find_postgres_pod "${ns}")" || {
    log "Skip physical for namespace '${ns}': no Running pod matching ${PG_LABEL}"
    return 0
  }
  local PG_USER="${PG_USER}" PG_DB="${PG_DB}"
  resolve_pg_identity "${ns}" "${pod}"

  stamp="$(timestamp_utc)"
  tmp_dir="$(mktemp -d)"
  local_file="${tmp_dir}/base.tar.gz"
  s3_uri="s3://${BACKUP_BUCKET}/${ns}/physical/${stamp}/base.tar.gz"

  log "Physical backup ns=${ns} pod=${pod} -> ${s3_uri}"
  # -Ft -z: tar format gzip; -X fetch: include required WAL in the tar (standalone restore)
  if ! kubectl -n "${ns}" exec "${pod}" -- \
    pg_basebackup -U "${PG_USER}" -D - -Ft -X fetch -z -c fast \
    > "${local_file}"; then
    rm -rf "${tmp_dir}"
    die "pg_basebackup failed for ns=${ns}"
  fi

  # pg_basebackup -D - -Ft writes to stdout as a single tar stream when one tablespace
  aws s3 cp "${local_file}" "${s3_uri}" $(s3_cp_args)
  rm -rf "${tmp_dir}"
  log "Physical upload OK: ${s3_uri}"
  prune_backups "${ns}" "physical" "${PHYSICAL_KEEP}"
}

resolve_namespaces() {
  local arg="${1:-}"
  if [[ -n "${arg}" ]]; then
    echo "${arg}"
  else
    printf '%s\n' "${NAMESPACES_DEFAULT[@]}"
  fi
}

install_cron() {
  local script_path env_example

  [[ "$(id -u)" -eq 0 ]] || die "install-cron must run as root"

  script_path="$(readlink -f "${SCRIPT_DIR}/backup.sh" 2>/dev/null || realpath "${SCRIPT_DIR}/backup.sh" 2>/dev/null || echo "${SCRIPT_DIR}/backup.sh")"
  [[ -f "${CRON_SRC}" ]] || die "Cron template missing: ${CRON_SRC}"

  install -d -m 0755 /etc/taskpulse
  if [[ ! -f "${BACKUP_ENV_FILE}" ]]; then
    env_example="${BACKUP_ENV_FILE}"
    cat > "${env_example}" <<EOF
# TaskPulse DB backup settings (do not commit real secrets here)
BACKUP_BUCKET=taskpulse-db-backups-change-me-unique
# AWS_REGION=ap-southeast-1
# PG_LABEL=app.kubernetes.io/name=postgres
# PG_DB and PG_USER default to each postgres pod's POSTGRES_DB / POSTGRES_USER.
# Setting them here overrides every namespace.
# PHYSICAL_KEEP=3
# DUMP_KEEP=7
# KUBECONFIG=/etc/rancher/k3s/k3s.yaml
EOF
    chmod 0644 "${env_example}"
    log "Created example ${env_example} — set BACKUP_BUCKET before relying on cron"
  fi

  # Rewrite SCRIPT_PATH placeholder if present; otherwise install with absolute path injection
  # Strip CR in case the repo was checked out on Windows
  sed -e "s|__BACKUP_SCRIPT__|${script_path}|g" \
      -e "s|__BACKUP_ENV__|${BACKUP_ENV_FILE}|g" \
      -e 's/\r$//' \
      "${CRON_SRC}" > "${CRON_DST}"
  chmod 0644 "${CRON_DST}"
  log "Installed cron at ${CRON_DST}"
  log "Physical 02:15 UTC daily; dump 03:15 UTC daily (uat + prod)"
}

usage() {
  cat <<EOF
Usage: $0 <physical|dump|all|install-cron> [namespace]

  physical [ns]   pg_basebackup -> S3 (keep ${PHYSICAL_KEEP})
  dump [ns]       pg_dump | gzip -> S3 (keep ${DUMP_KEEP})
  all [ns]        both physical and dump
  install-cron    install /etc/cron.d/taskpulse-backup

Env file: ${BACKUP_ENV_FILE}
Required: BACKUP_BUCKET
EOF
}

main() {
  local mode="${1:-}"
  local ns_arg="${2:-}"
  local ns

  load_backup_env

  case "${mode}" in
    install-cron)
      install_cron
      return 0
      ;;
    physical|dump|all)
      require_tools
      require_bucket
      install -d -m 0755 /run/taskpulse
      exec 9>/run/taskpulse/db-maintenance.lock
      flock -n 9 || die "Another backup or restore is running"
      ;;
    -h|--help|help|"")
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "Unknown mode: ${mode}"
      ;;
  esac

  while IFS= read -r ns; do
    [[ -z "${ns}" ]] && continue
    case "${mode}" in
      physical) backup_physical "${ns}" ;;
      dump)     backup_dump "${ns}" ;;
      all)
        backup_physical "${ns}"
        backup_dump "${ns}"
        ;;
    esac
  done < <(resolve_namespaces "${ns_arg}")
}

main "$@"
