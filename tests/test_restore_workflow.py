import gzip
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
RESTORE = ROOT / "infra" / "scripts" / "restore.sh"


def bash_path():
    if os.name == "nt":
        git = shutil.which("git")
        if git:
            candidate = Path(git).resolve().parent.parent / "bin" / "bash.exe"
            if candidate.exists():
                return str(candidate)
    return shutil.which("bash")


class RestoreWorkflowTest(unittest.TestCase):
    def run_script(self, body, directory, **extra_env):
        env = os.environ.copy()
        env.update(
            BACKUP_ENV_FILE=(directory / "missing.env").as_posix(),
            TRACE=(directory / "trace").as_posix(),
            STATE=directory.as_posix(),
            **extra_env,
        )
        return subprocess.run(
            [bash_path(), "-c", 'source <(sed \'$d\' "$1")\n' + body,
             "restore-test", RESTORE.as_posix()],
            env=env, text=True, capture_output=True, check=False,
        )

    def test_dump_recreates_database_before_transactional_restore(self):
        for fail_restore in ("0", "1"):
            with self.subTest(fail_restore=fail_restore), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                with gzip.open(root / "dump.gz", "wb") as stream:
                    stream.write(b"SELECT 1;\n")
                result = self.run_script(
                    r'''
PG_USER=owner
PG_DB=taskpulse
kubectl() {
  case "$*" in
    *"--single-transaction"*)
      cat >/dev/null
      echo restore >> "$TRACE"
      [[ "$FAIL_RESTORE" == 0 ]]
      ;;
    *"template1"*)
      sql="$(cat)"
      if [[ "$sql" == *pg_get_userbyid* ]]; then
        echo owner
      else
        printf '%s\n' "$sql" > "$STATE/sql"
        echo recreate >> "$TRACE"
      fi
      ;;
    *) echo verify >> "$TRACE" ;;
  esac
}
restore_dump uat postgres-pod "$STATE/dump.gz"
''', root, FAIL_RESTORE=fail_restore,
                )
                self.assertEqual(result.returncode == 0, fail_restore == "0", result.stderr)
                sql = (root / "sql").read_text(encoding="utf-8")
                self.assertIn("DROP DATABASE %I WITH (FORCE)", sql)
                self.assertIn("CREATE DATABASE %I OWNER %I TEMPLATE template0", sql)
                events = (root / "trace").read_text(encoding="utf-8").splitlines()
                self.assertEqual(events, ["recreate", "restore"] + (["verify"] if fail_restore == "0" else []))

    def test_resume_waits_for_database_health_before_starting_ui(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "replicas").write_text(
                "task-ui\t2\nstatus-service\t1\ntask-service\t1\n", encoding="utf-8"
            )
            (root / "application.json").write_text(
                json.dumps({"spec": {"syncPolicy": {"automated": {"selfHeal": True}}}}),
                encoding="utf-8",
            )
            result = self.run_script(
                r'''
RESTORE_STATE="$STATE"
RESTORE_ARMED=1
kubectl() { printf '%s\n' "$*" >> "$TRACE"; }
python3() { python "$@"; }
resume_applications uat
''', root,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            trace = (root / "trace").read_text(encoding="utf-8")
            health = trace.index("exec deployment/task-service")
            ui = trace.index("scale deployment/task-ui --replicas=2")
            patch = trace.index("patch application app-uat")
            self.assertLess(health, ui)
            self.assertLess(ui, patch)
            self.assertIn('"selfHeal": true', trace)

    def test_failure_disables_sync_and_stops_applications(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            result = self.run_script(
                r'''
RESTORE_NS=uat
RESTORE_STATE="$STATE"
RESTORE_ARMED=1
kubectl() { printf '%s\n' "$*" >> "$TRACE"; }
trap restore_exit EXIT
false
''', root,
            )
            self.assertNotEqual(result.returncode, 0)
            trace = (root / "trace").read_text(encoding="utf-8")
            self.assertIn("patch application app-uat", trace)
            for app in ("task-ui", "task-service", "status-service"):
                self.assertIn(f"scale deployment/{app} --replicas=0", trace)

    def test_running_argocd_operation_prevents_scaling(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            result = self.run_script(
                r'''
kubectl() {
  printf '%s\n' "$*" >> "$TRACE"
  if [[ "$*" == *"get application"* ]]; then
    printf '{"status":{"operationState":{"phase":"Running"}}}'
  fi
}
python3() { python "$@"; }
stop_applications uat
''', root,
            )
            self.assertNotEqual(result.returncode, 0)
            trace = (root / "trace").read_text(encoding="utf-8")
            self.assertNotIn("scale deployment/", trace)

    def test_pod_listing_failure_does_not_count_as_stopped(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = self.run_script(
                'kubectl() { return 1; }\nwait_no_pods uat\necho unsafe',
                Path(tmp),
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("unsafe", result.stdout)

    def test_physical_restore_replaces_only_the_target_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pgdata = root / "pgdata"
            pgdata.mkdir()
            (pgdata / "old").write_text("old", encoding="utf-8")
            source = root / "PG_VERSION"
            source.write_text("16\n", encoding="utf-8")
            with tarfile.open(root / "backup.tar.gz", "w:gz") as archive:
                archive.add(source, arcname="PG_VERSION")
            result = self.run_script(
                r'''
scale_workload() { printf 'scale %s\n' "$3" >> "$TRACE"; }
wait_no_pods() { echo stopped >> "$TRACE"; }
wait_pod_ready() { echo ready >> "$TRACE"; }
chown() { :; }
if command -v cygpath >/dev/null 2>&1; then STATE="$(cygpath -u "$STATE")"; fi
restore_physical uat deployment/postgres "$STATE/pgdata" "$STATE/backup.tar.gz"
''', root,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((pgdata / "old").exists())
            self.assertEqual((pgdata / "PG_VERSION").read_text(encoding="utf-8"), "16\n")
            self.assertEqual(
                (root / "trace").read_text(encoding="utf-8").splitlines(),
                ["scale 0", "stopped", "scale 1", "ready"],
            )

    def test_archive_validation_rejects_parent_paths_and_links(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name, kind in (("../outside", tarfile.REGTYPE), ("link", tarfile.SYMTYPE)):
                with self.subTest(name=name):
                    with tarfile.open(root / "backup.tar.gz", "w:gz") as archive:
                        member = tarfile.TarInfo(name)
                        member.type = kind
                        if kind == tarfile.SYMTYPE:
                            member.linkname = "/outside"
                        archive.addfile(member)
                    result = self.run_script(
                        'python3() { python "$@"; }\nvalidate_physical_archive "$STATE/backup.tar.gz"',
                        root,
                    )
                    self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
