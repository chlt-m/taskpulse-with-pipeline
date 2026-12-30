#!/usr/bin/env bash
set -euo pipefail

case "${TF_ACTION:-}" in
  plan|apply|destroy) ;;
  *) echo "::error::Invalid Terraform action." >&2; exit 1 ;;
esac

for var_name in AWS_ROLE_TO_ASSUME TF_STATE_BUCKET TF_VAR_allowed_ssh_cidr TF_VAR_ec2_key_name TF_VAR_backup_bucket_name; do
  if [[ -z "${!var_name:-}" ]]; then
    echo "::error::Missing required secret or variable: $var_name" >&2
    exit 1
  fi
done

for var_name in TF_VAR_allowed_admin_cidr TF_VAR_availability_zone TF_VAR_ec2_ami_id; do
  if [[ -z "${!var_name:-}" ]]; then
    unset "$var_name"
  fi
done

work_dir="$(mktemp -d "${RUNNER_TEMP:?}/terraform-ci.XXXXXXXX")"
trap 'rm -f "$work_dir/tfplan" "$work_dir/terraform.log" "$work_dir/terraform.stderr"; rmdir "$work_dir"' EXIT

plan_args=(-input=false -no-color "-out=$work_dir/tfplan")
if [[ "$TF_ACTION" == "destroy" ]]; then
  plan_args+=(-destroy)
fi

if ! terraform plan "${plan_args[@]}" >"$work_dir/terraform.log" 2>"$work_dir/terraform.stderr"; then
  echo "::error::Terraform plan failed. See diagnostics below." >&2
  sed 's/^/  /' "$work_dir/terraform.stderr" >&2
  exit 1
fi
echo "Terraform plan completed. Plan details are not published."

if [[ "$TF_ACTION" != "plan" ]]; then
  if ! terraform apply -input=false -no-color -auto-approve "$work_dir/tfplan" >"$work_dir/terraform.log" 2>"$work_dir/terraform.stderr"; then
    echo "::error::Terraform apply failed. See diagnostics below; changes may be partial." >&2
    sed 's/^/  /' "$work_dir/terraform.stderr" >&2
    exit 1
  fi
  echo "Terraform $TF_ACTION completed."
fi
