#!/usr/bin/env bash
set -euo pipefail

case "${TF_ACTION:-}" in
  plan|plan-destroy|apply|destroy) ;;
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
trap 'rm -f "$work_dir/tfplan" "$work_dir/terraform.log" "$work_dir/summary"; rmdir "$work_dir"' EXIT

plan_args=(-input=false -no-color "-out=$work_dir/tfplan")
if [[ "$TF_ACTION" == "destroy" || "$TF_ACTION" == "plan-destroy" ]]; then
  plan_args+=(-destroy)
fi

if ! terraform plan "${plan_args[@]}" >"$work_dir/terraform.log" 2>&1; then
  echo "::error::Terraform plan failed. Inspect diagnostics locally in a secure environment." >&2
  exit 1
fi
echo "Terraform plan completed. Plan details are not published."

if [[ "$TF_ACTION" == "plan-destroy" ]]; then
  if ! terraform show -json "$work_dir/tfplan" 2>>"$work_dir/terraform.log" |
    node -e '
      let input = "";
      process.stdin.setEncoding("utf8");
      process.stdin.on("data", chunk => input += chunk);
      process.stdin.on("end", () => {
        const plan = JSON.parse(input);
        const changes = plan.resource_changes ?? [];
        if (!Array.isArray(changes)) throw new Error("Invalid resource changes");
        const lines = [];
        for (const resource of changes) {
          const actions = resource.change?.actions;
          if (typeof resource.address !== "string" || !Array.isArray(actions) ||
              !actions.length || !actions.every(action => typeof action === "string" && /^[a-z-]+$/.test(action))) {
            throw new Error("Invalid resource change");
          }
          if (actions.length === 1 && actions[0] === "no-op") continue;
          lines.push(`  ${JSON.stringify(resource.address)}: ${actions.join(", ")}`);
        }
        console.log(`Destroy plan resource changes: ${lines.length}`);
        console.log(lines.length ? lines.join("\n") : "  No resource changes.");
      });
    ' >"$work_dir/summary" 2>>"$work_dir/terraform.log"; then
    echo "::error::Failed to generate destroy plan summary. Inspect diagnostics locally in a secure environment." >&2
    exit 1
  fi
  cat "$work_dir/summary"
fi

if [[ "$TF_ACTION" == "apply" || "$TF_ACTION" == "destroy" ]]; then
  if ! terraform apply -input=false -no-color -auto-approve "$work_dir/tfplan" >"$work_dir/terraform.log" 2>&1; then
    echo "::error::Terraform apply failed. Inspect diagnostics and state locally in a secure environment; changes may be partial." >&2
    exit 1
  fi
  echo "Terraform $TF_ACTION completed."
fi
