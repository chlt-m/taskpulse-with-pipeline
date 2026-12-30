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
                "echo FAKE_PLAN_OR_OUTPUT\n"
                "echo \"FAKE_DIAGNOSTIC_$1\" >&2\n"
                "if [[ \"$1\" == \"$MOCK_FAILURE\" ]]; then exit 1; fi\n"
                "if [[ \"$1\" == plan ]]; then\n"
                "  for arg in \"$@\"; do\n"
                "    case \"$arg\" in -out=*) : > \"${arg#-out=}\" ;; esac\n"
                "  done\n"
                "else\n"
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

    def test_failure_reports_only_failed_command_diagnostics(self):
        for failure in ("plan", "apply"):
            with self.subTest(failure=failure):
                result, calls = self.run_ci("apply", failure)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f"Terraform {failure} failed", result.stderr)
                self.assertIn(f"FAKE_DIAGNOSTIC_{failure}", result.stderr)
                if failure == "apply":
                    self.assertNotIn("FAKE_DIAGNOSTIC_plan", result.stderr)
                self.assertEqual(len(calls), 1 if failure == "plan" else 2)


if __name__ == "__main__":
    unittest.main()
