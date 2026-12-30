import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "infra" / "scripts"))

from dockerhub_cleanup import live_tags, main, overlay_tags, tags_to_delete  # noqa: E402


def tag(env, number):
    return {"name": f"{env}-{number:040x}", "tag_last_pushed": f"2026-01-{number:02d}T00:00:00Z"}


def workload_list(*items):
    deployments = [
        {"kind": "Deployment", "metadata": {"name": name},
         "spec": {"template": {"spec": {"containers": [{"image": "example/other:latest"}]}}}}
        for name in ("task-service", "status-service", "task-ui")
    ]
    return json.dumps({"kind": "List", "items": deployments + list(items)})


class RetentionTest(unittest.TestCase):
    def test_keeps_newest_per_environment(self):
        tags = [tag("uat", n) for n in (1, 3, 2)] + [tag("prod", 1)]
        self.assertEqual(tags_to_delete(tags, set(), keep=2), [tag("uat", 1)["name"]])

    def test_never_deletes_deployed_or_unrecognised_tags(self):
        tags = [tag("uat", 1), tag("uat", 2), {"name": "latest"}, {"name": "uat-manual"}]
        self.assertEqual(tags_to_delete(tags, {tag("uat", 1)["name"]}, keep=1), [])

    def test_refuses_overlay_without_tags(self):
        with self.assertRaises(ValueError):
            overlay_tags("images: []\n")

    @patch("dockerhub_cleanup.subprocess.check_output")
    def test_protects_live_pods_and_rollout_templates(self, check_output):
        pod_tag = tag("uat", 1)["name"]
        rollout_tag = tag("prod", 2)["name"]
        check_output.side_effect = [
            workload_list(
                {"kind": "Pod", "spec": {"containers": [
                    {"image": f"example/taskpulse-task-service:{pod_tag}@sha256:abc"}
                ]}}
            ),
            workload_list(
                {"kind": "ReplicaSet", "spec": {"template": {"spec": {
                    "containers": [{"image": f"example/taskpulse-task-ui:{rollout_tag}"}]
                }}}}
            ),
        ]
        protected = live_tags()
        self.assertEqual(protected, {pod_tag, rollout_tag})
        self.assertEqual(tags_to_delete([tag("uat", 1), tag("uat", 3)], protected, keep=1), [])

    @patch("dockerhub_cleanup.subprocess.check_output")
    def test_fails_closed_when_cluster_access_fails(self, check_output):
        check_output.side_effect = subprocess.CalledProcessError(1, "kubectl")
        with self.assertRaises(subprocess.CalledProcessError):
            live_tags()

    @patch("dockerhub_cleanup.subprocess.check_output")
    def test_fails_closed_for_digest_only_taskpulse_image(self, check_output):
        check_output.return_value = workload_list(
            {"kind": "Pod", "spec": {"containers": [
                {"image": "example/taskpulse-task-service@sha256:abc"}
            ]}}
        )
        with self.assertRaises(ValueError):
            live_tags()

    @patch("dockerhub_cleanup.subprocess.check_output")
    def test_fails_closed_if_expected_deployments_are_missing(self, check_output):
        check_output.return_value = json.dumps({"kind": "List", "items": []})
        with self.assertRaisesRegex(ValueError, "Missing deployments"):
            live_tags()

    @patch("dockerhub_cleanup.request")
    @patch("dockerhub_cleanup.live_tags", side_effect=subprocess.CalledProcessError(1, "kubectl"))
    @patch("dockerhub_cleanup.deployed_tags", return_value=set())
    @patch("dockerhub_cleanup.subprocess.check_output", return_value="https://github.com/example/repo.git")
    @patch.dict("os.environ", {"DOCKERHUB_CLEANUP_APPLY": "true", "DH_USER": "example",
                              "DH_PASS": "password", "GH_API_TOKEN": "token"})
    def test_does_not_contact_docker_hub_if_cluster_check_fails(self, _, __, ___, request):
        with self.assertRaises(subprocess.CalledProcessError):
            main()
        request.assert_not_called()

    @patch("dockerhub_cleanup.request")
    @patch("dockerhub_cleanup.list_tags")
    @patch("dockerhub_cleanup.live_tags")
    @patch("dockerhub_cleanup.deployed_tags", return_value=set())
    @patch("dockerhub_cleanup.subprocess.check_output", return_value="https://github.com/example/repo.git")
    @patch.dict("os.environ", {"DOCKERHUB_CLEANUP_APPLY": "true", "DH_USER": "example",
                              "DH_PASS": "password", "GH_API_TOKEN": "token"})
    def test_rechecks_live_tags_before_deleting(self, _, __, get_live, get_tags, request):
        old = tag("uat", 1)["name"]
        get_live.side_effect = [set(), {old}]
        get_tags.side_effect = [[tag("uat", i) for i in range(1, 12)], [], []]
        request.return_value = '{"access_token": "token"}'
        main()
        self.assertEqual(request.call_count, 1)


if __name__ == "__main__":
    unittest.main()
