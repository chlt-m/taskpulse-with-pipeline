import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


def bash_path():
    if os.name == "nt":
        git = shutil.which("git")
        if git:
            candidate = Path(git).resolve().parent.parent / "bin" / "bash.exe"
            if candidate.exists():
                return str(candidate)
    return shutil.which("bash")


class PostgresScriptSelectorTest(unittest.TestCase):
    def test_find_postgres_uses_default_and_configured_labels(self):
        for script in ("backup.sh", "restore.sh"):
            for label, configured in (
                ("app.kubernetes.io/name=postgres", False),
                ("app=custom-postgres", True),
            ):
                with self.subTest(script=script, configured=configured):
                    with tempfile.TemporaryDirectory() as tmp:
                        env = os.environ.copy()
                        env.pop("PG_LABEL", None)
                        env["BACKUP_ENV_FILE"] = (Path(tmp) / "missing.env").as_posix()
                        env["EXPECTED_LABEL"] = label
                        if configured:
                            env["PG_LABEL"] = label
                        result = subprocess.run(
                            [
                                bash_path(),
                                "-c",
                                """
source <(sed '$d' "$1")
load_backup_env
kubectl() {
  [[ " $* " == *" -l $EXPECTED_LABEL "* ]] || return 1
  printf postgres-pod
}
find_postgres_pod uat
""",
                                "selector-test",
                                (ROOT / "infra" / "scripts" / script).as_posix(),
                            ],
                            env=env,
                            text=True,
                            capture_output=True,
                            check=False,
                        )
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertEqual(result.stdout, "postgres-pod")

    def test_db_identity_follows_each_namespace_unless_overridden(self):
        for override, expected in (
            ("", "user_uat/db_uat user_prod/db_prod "),
            ("admin", "admin/db_uat admin/db_prod "),
        ):
            with self.subTest(override=override):
                with tempfile.TemporaryDirectory() as tmp:
                    env = os.environ.copy()
                    env.pop("PG_DB", None)
                    env["PG_USER"] = override
                    env["BACKUP_ENV_FILE"] = (Path(tmp) / "missing.env").as_posix()
                    env["BACKUP_BUCKET"] = "bucket"
                    result = subprocess.run(
                        [
                            bash_path(),
                            "-c",
                            """
source <(sed '$d' "$1")
load_backup_env
find_postgres_pod() { printf pod; }
kubectl() {
  case "$*" in
    *"printenv POSTGRES_USER") echo "user_$2" ;;
    *"printenv POSTGRES_DB") echo "db_$2" ;;
    *pg_dump*) printf '%s/%s ' "$8" "${10}" >&3 ;;
  esac
}
aws() { :; }
prune_backups() { :; }
exec 3>&1
for ns in uat prod; do backup_dump "$ns" >/dev/null; done
""",
                            "identity-test",
                            (ROOT / "infra" / "scripts" / "backup.sh").as_posix(),
                        ],
                        env=env,
                        text=True,
                        capture_output=True,
                        check=False,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout, expected)


if __name__ == "__main__":
    unittest.main()
