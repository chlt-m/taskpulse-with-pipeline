#!/usr/bin/env python3
"""Delete old TaskPulse release tags from Docker Hub.

Dry-run unless DOCKERHUB_CLEANUP_APPLY=true.
Requires DH_USER, DH_PASS (Read, Write, Delete to apply) and GH_API_TOKEN.
kubectl must have read access to workloads in both uat and prod.
"""

import json
import os
import re
import subprocess
import sys
import urllib.request

HUB = "https://hub.docker.com"
REPOSITORIES = ("taskpulse-task-service", "taskpulse-status-service", "taskpulse-task-ui")
REQUIRED_DEPLOYMENTS = {"task-service", "status-service", "task-ui"}
# Each overlay is read from the branch that Argo CD deploys it from.
DEPLOYED = (("dev", "uat"), ("main", "prod"))
RELEASE_TAG = re.compile(r"(uat|prod)-[0-9a-f]{40}")
KEEP_PER_ENV = 10
WORKLOADS = "pods,deployments,replicasets,statefulsets,daemonsets,jobs,cronjobs"


def request(url, token=None, method="GET", body=None, accept="application/json"):
    headers = {"Accept": accept, "Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    data = json.dumps(body).encode() if body else None
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=30) as response:
        return response.read().decode()


def overlay_tags(kustomization):
    tags = set(re.findall(r"^\s*newTag:\s*[\"']?([\w.-]+)", kustomization, re.MULTILINE))
    if not tags:
        raise ValueError("No newTag found in overlay; refusing to delete anything.")
    return tags


def deployed_tags(repo_slug, github_token):
    protected = set()
    for branch, env in DEPLOYED:
        url = (
            f"https://api.github.com/repos/{repo_slug}/contents/"
            f"infra/gitops/overlays/{env}/kustomization.yaml?ref={branch}"
        )
        protected |= overlay_tags(request(url, github_token, accept="application/vnd.github.raw+json"))
    return protected


def live_tags():
    protected = set()
    for _, namespace in DEPLOYED:
        output = subprocess.check_output(
            ["kubectl", "-n", namespace, "get", WORKLOADS, "-o", "json", "--request-timeout=15s"],
            text=True,
            timeout=30,
        )
        result = json.loads(output)
        if result.get("kind") != "List" or not isinstance(result.get("items"), list):
            raise ValueError(f"Unexpected Kubernetes workload list in {namespace}.")
        deployments = {
            item["metadata"]["name"] for item in result["items"] if item["kind"] == "Deployment"
        }
        missing = REQUIRED_DEPLOYMENTS - deployments
        if missing:
            raise ValueError(f"Missing deployments in {namespace}: {', '.join(sorted(missing))}")
        for item in result["items"]:
            kind = item["kind"]
            if kind == "Pod":
                pod_spec = item["spec"]
            elif kind == "CronJob":
                pod_spec = item["spec"]["jobTemplate"]["spec"]["template"]["spec"]
            elif kind in ("Deployment", "ReplicaSet", "StatefulSet", "DaemonSet", "Job"):
                pod_spec = item["spec"]["template"]["spec"]
            else:
                raise ValueError(f"Unexpected Kubernetes workload kind: {kind}")
            containers = pod_spec["containers"]
            for key in ("initContainers", "ephemeralContainers"):
                containers = containers + pod_spec.get(key, [])
            for container in containers:
                image = container["image"].split("@", 1)[0].rsplit("/", 1)[-1]
                repository, separator, image_tag = image.partition(":")
                if repository in REPOSITORIES and not separator:
                    raise ValueError(f"Cannot determine the tag for {repository} in {namespace}.")
                if separator and RELEASE_TAG.fullmatch(image_tag):
                    protected.add(image_tag)
    return protected


def tags_to_delete(tags, protected, keep=KEEP_PER_ENV):
    releases = {"uat": [], "prod": []}
    for tag in tags:
        match = RELEASE_TAG.fullmatch(tag["name"])
        if match:
            releases[match.group(1)].append(tag)

    doomed = []
    for group in releases.values():
        group.sort(key=lambda t: t.get("tag_last_pushed") or t.get("last_updated") or "", reverse=True)
        doomed += [t["name"] for t in group[keep:] if t["name"] not in protected]
    return doomed


def list_tags(namespace, repository, token):
    url = f"{HUB}/v2/namespaces/{namespace}/repositories/{repository}/tags?page_size=100"
    tags = []
    while url:
        page = json.loads(request(url, token))
        tags += page["results"]
        url = page.get("next")
    return tags


def main():
    apply = os.environ.get("DOCKERHUB_CLEANUP_APPLY") == "true"
    namespace = os.environ["DH_USER"].strip()

    origin = subprocess.check_output(["git", "remote", "get-url", "origin"], text=True).strip()
    match = re.fullmatch(r"https://github\.com/([^/]+/[^/]+?)(?:\.git)?", origin)
    if not match:
        sys.exit("Expected an HTTPS GitHub origin URL.")

    github_token = os.environ["GH_API_TOKEN"]
    protected = deployed_tags(match.group(1), github_token) | live_tags()
    login = {"identifier": namespace, "secret": os.environ["DH_PASS"]}
    token = json.loads(request(f"{HUB}/v2/auth/token", method="POST", body=login))["access_token"]

    print(f"Mode: {'APPLY' if apply else 'DRY-RUN'}; protected tags: {sorted(protected)}")
    for repository in REPOSITORIES:
        tags = list_tags(namespace, repository, token)
        doomed = tags_to_delete(tags, protected)
        print(f"{repository}: {len(tags)} tag(s), {len(doomed)} to delete")
        for name in doomed:
            print(f"  {'delete' if apply else 'would delete'} {name}")
            if apply:
                protected = deployed_tags(match.group(1), github_token) | live_tags()
                if name in protected:
                    print(f"  skip {name}: now protected")
                    continue
                request(f"{HUB}/v2/repositories/{namespace}/{repository}/tags/{name}/", token, method="DELETE")


if __name__ == "__main__":
    main()
