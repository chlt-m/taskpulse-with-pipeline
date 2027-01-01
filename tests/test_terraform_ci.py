import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "infra" / "terraform" / "run-ci.sh"


def bash_path():
    if os.name == "nt":
        git = shutil.which("git")
        if git:
            candidate = Path(git).resolve().parent.parent / "bin" / "bash.exe"
            if candidate.exists():
                return str(candidate)
    return shutil.which("bash")


class TerraformCITest(unittest.TestCase):
    def run_ci(self, action, failure=""):
        with tempfile.TemporaryDirectory() as tmp:
            temp = Path(tmp)
            mock = temp / "terraform"
            mock.write_text(
                "#!/usr/bin/env bash\n"
                "echo \"$*\" >> \"$MOCK_CALLS\"\n"
                "echo \"FAKE_DIAGNOSTIC_$1\" >&2\n"
                "if [[ \"$1\" == \"$MOCK_FAILURE\" ]]; then exit 1; fi\n"
                "if [[ \"$1\" == plan ]]; then\n"
                "  echo FAKE_PLAN_OR_OUTPUT\n"
                "  for arg in \"$@\"; do\n"
                "    case \"$arg\" in -out=*) : > \"${arg#-out=}\" ;; esac\n"
                "  done\n"
                "elif [[ \"$1\" == show ]]; then\n"
                "  [[ -f \"${@: -1}\" ]] || exit 1\n"
                "  if [[ \"$MOCK_INVALID_JSON\" == true ]]; then echo invalid; exit 0; fi\n"
                "  if [[ \"$MOCK_EMPTY_PLAN\" == true ]]; then echo '{\"resource_changes\":[]}'; exit 0; fi\n"
                "  echo '{\"resource_changes\":[{\"address\":\"aws_instance.host\","
                "\"change\":{\"actions\":[\"delete\"],\"before\":{\"secret\":\"FAKE_PLAN_OR_OUTPUT\"}}},"
                "{\"address\":\"aws_s3_bucket.backup\","
                "\"change\":{\"actions\":[\"delete\"]}},"
                "{\"address\":\"aws_instance.unchanged\","
                "\"change\":{\"actions\":[\"no-op\"]}}]}'\n"
                "else\n"
                "  echo FAKE_PLAN_OR_OUTPUT\n"
                "  [[ -f \"${@: -1}\" ]] || exit 1\n"
                "fi\n",
                encoding="utf-8",
            )
            mock.chmod(0o755)
            calls = temp / "calls"
            env = os.environ.copy()
            env.update(
                PATH=f"{temp}{os.pathsep}{env['PATH']}",
                RUNNER_TEMP=temp.as_posix(),
                MOCK_CALLS=calls.as_posix(),
                MOCK_FAILURE=failure,
                MOCK_INVALID_JSON="true" if failure == "invalid-json" else "false",
                MOCK_EMPTY_PLAN="true" if failure == "empty" else "false",
                TF_ACTION=action,
                AWS_ROLE_TO_ASSUME="role",
                TF_STATE_BUCKET="state",
                TF_VAR_allowed_ssh_cidr="cidr",
                TF_VAR_ec2_key_name="key",
                TF_VAR_backup_bucket_name="backup",
            )
            result = subprocess.run(
                [bash_path(), SCRIPT.as_posix()],
                env=env,
                text=True,
                capture_output=True,
                check=False,
            )
            commands = calls.read_text(encoding="utf-8").splitlines() if calls.exists() else []
            self.assertNotIn("FAKE_PLAN_OR_OUTPUT", result.stdout + result.stderr)
            self.assertFalse(list(temp.glob("terraform-ci.*")))
            return result, commands

    def test_plan_does_not_apply(self):
        result, calls = self.run_ci("plan")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("FAKE_DIAGNOSTIC", result.stdout + result.stderr)
        self.assertEqual(len(calls), 1)
        self.assertTrue(calls[0].startswith("plan "))

    def test_apply_and_destroy_use_saved_plan(self):
        for action in ("apply", "destroy"):
            with self.subTest(action=action):
                result, calls = self.run_ci(action)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn("FAKE_DIAGNOSTIC", result.stdout + result.stderr)
                self.assertEqual(len(calls), 2)
                self.assertEqual("-destroy" in calls[0], action == "destroy")
                self.assertTrue(calls[1].startswith("apply "))

    def test_destroy_plan_only_reports_resource_changes(self):
        result, calls = self.run_ci("plan-destroy")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(calls), 2)
        self.assertTrue(calls[0].startswith("plan "))
        self.assertIn("-destroy", calls[0])
        self.assertTrue(calls[1].startswith("show -json "))
        self.assertIn('Destroy plan resource changes: 2', result.stdout)
        self.assertIn('"aws_instance.host": delete', result.stdout)
        self.assertIn('"aws_s3_bucket.backup": delete', result.stdout)
        self.assertNotIn("aws_instance.unchanged", result.stdout)
        self.assertNotIn("FAKE_DIAGNOSTIC", result.stdout + result.stderr)

    def test_destroy_plan_reports_no_changes(self):
        result, calls = self.run_ci("plan-destroy", "empty")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Destroy plan resource changes: 0", result.stdout)
        self.assertIn("No resource changes.", result.stdout)
        self.assertEqual(len(calls), 2)

    def test_destroy_plan_summary_failures_are_reported(self):
        for failure in ("show", "invalid-json"):
            with self.subTest(failure=failure):
                result, calls = self.run_ci("plan-destroy", failure)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Failed to generate destroy plan summary", result.stderr)
                self.assertNotIn("Destroy plan resource changes", result.stdout)
                self.assertNotIn("FAKE_DIAGNOSTIC", result.stdout + result.stderr)
                self.assertEqual(len(calls), 2)

    def test_failure_is_reported_without_publishing_diagnostics(self):
        for failure in ("plan", "apply"):
            with self.subTest(failure=failure):
                result, calls = self.run_ci("apply", failure)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f"Terraform {failure} failed", result.stderr)
                self.assertNotIn("FAKE_DIAGNOSTIC", result.stdout + result.stderr)
                self.assertEqual(len(calls), 1 if failure == "plan" else 2)


if __name__ == "__main__":
    unittest.main()
