// TaskPulse Mini — CI / DevSecOps pipeline (Milestone 5)
// Branches: dev -> overlays/uat ; main -> overlays/prod
// Credentials (Jenkins): dockerhub, git-credentials, github-api-token

pipeline {
  agent any

  options {
    timestamps()
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  environment {
    // Enable deletion only during a window without concurrent deployments or rollbacks.
    DOCKERHUB_CLEANUP_APPLY = 'false'
  }

  stages {
    stage('Checkout') {
      steps {
        checkout scm
        script {
          env.GIT_SHA = sh(script: 'git rev-parse HEAD', returnStdout: true).trim()
          env.GIT_COMMIT_SUBJECT = sh(script: 'git log -1 --format=%s', returnStdout: true).trim()
          env.IS_PULL_REQUEST = env.CHANGE_ID?.trim() ? 'true' : 'false'
          env.PUBLISH_ALLOWED = 'false'

          if (env.IS_PULL_REQUEST == 'true') {
            if (!(env.CHANGE_TARGET in ['dev', 'main'])) {
              error("Unsupported PR target '${env.CHANGE_TARGET}'. Only 'dev' and 'main' are allowed.")
            }
            env.BRANCH_NAME_SAFE = env.CHANGE_TARGET
          } else {
            env.BRANCH_NAME_SAFE = env.BRANCH_NAME ?: sh(
              script: 'git rev-parse --abbrev-ref HEAD',
              returnStdout: true
            ).trim()
            if (!(env.BRANCH_NAME_SAFE in ['dev', 'main'])) {
              error("Unsupported branch '${env.BRANCH_NAME_SAFE}'. Only 'dev' and 'main' are allowed.")
            }
          }

          env.ENV_NAME = (env.BRANCH_NAME_SAFE == 'main') ? 'prod' : 'uat'
          env.IMAGE_TAG = "${env.ENV_NAME}-${env.GIT_SHA}"
          env.OVERLAY_DIR = "infra/gitops/overlays/${env.ENV_NAME}"

          if (env.IS_PULL_REQUEST != 'true' &&
              (env.GIT_COMMIT_SUBJECT.contains('[skip jenkins]') || env.GIT_COMMIT_SUBJECT.contains('[skip ci]'))) {
            env.SKIP_PIPELINE = 'true'
            echo 'Skipping CI-generated GitOps commit.'
          } else {
            env.SKIP_PIPELINE = 'false'
          }

          echo "Branch=${env.BRANCH_NAME_SAFE} PR=${env.IS_PULL_REQUEST} env=${env.ENV_NAME} tag=${env.IMAGE_TAG}"
        }
      }
    }

    stage('Syntax Checks') {
      when {
        expression { env.SKIP_PIPELINE != 'true' }
      }
      steps {
        sh 'python3 -m compileall -q services/task-service/app services/status-service/app'
        sh '''#!/bin/bash
          set -euo pipefail
          docker run --rm --user "$(id -u):$(id -g)" \
            -e HOME=/tmp \
            -v "$WORKSPACE/services/task-ui:/workspace" \
            -w /workspace \
            node:22-alpine \
            sh -ec 'npm ci --cache /tmp/npm-cache && npm run build'
        '''
      }
    }

    stage('Secret Scan (Gitleaks)') {
      when {
        expression { env.SKIP_PIPELINE != 'true' }
      }
      steps {
        sh 'gitleaks detect --source . --config .gitleaks.toml --verbose --redact'
      }
    }

    stage('Dependency Audit') {
      when {
        expression { env.SKIP_PIPELINE != 'true' }
      }
      parallel {
        stage('Python dependencies') {
          steps {
            sh '''#!/bin/bash
              set -euo pipefail
              python3 -m venv .ci-tools
              . .ci-tools/bin/activate
              pip install --quiet -r requirements-ci.txt
              pip-audit -r services/task-service/requirements.txt
              pip-audit -r services/status-service/requirements.txt
            '''
          }
        }
        stage('UI dependencies') {
          steps {
            sh '''#!/bin/bash
              set -euo pipefail
              docker run --rm --user "$(id -u):$(id -g)" \
                -e HOME=/tmp \
                -v "$WORKSPACE/services/task-ui:/workspace" \
                -w /workspace \
                node:22-alpine \
                npm audit --audit-level=high --cache /tmp/npm-cache
            '''
          }
        }
      }
    }

    stage('Unit Tests') {
      when {
        expression { env.SKIP_PIPELINE != 'true' }
      }
      parallel {
        stage('task-service') {
          steps {
            dir('services/task-service') {
              sh '''#!/bin/bash
                set -euo pipefail
                python3 -m venv .venv
                . .venv/bin/activate
                pip install --quiet --upgrade pip
                pip install --quiet -r requirements.txt
                pytest -q
              '''
            }
          }
        }
        stage('status-service') {
          steps {
            dir('services/status-service') {
              sh '''#!/bin/bash
                set -euo pipefail
                python3 -m venv .venv
                . .venv/bin/activate
                pip install --quiet --upgrade pip
                pip install --quiet -r requirements.txt
                pytest -q
              '''
            }
          }
        }
        stage('image retention') {
          steps {
            sh "python3 -m unittest discover -s tests -p 'test_dockerhub_cleanup.py'"
          }
        }
      }
    }

    stage('Integration Tests (PostgreSQL and APIs)') {
      when {
        expression { env.SKIP_PIPELINE != 'true' }
      }
      steps {
        script {
          def jobSuffix = env.IS_PULL_REQUEST == 'true' ? "pr-${env.CHANGE_ID}" : env.BRANCH_NAME_SAFE
          env.COMPOSE_PROJECT_NAME = ("taskpulse-ci-${env.BUILD_NUMBER}-${jobSuffix}").toLowerCase().replaceAll(/[^a-z0-9-]/, '-')
        }
        sh '''#!/bin/bash
          set -euo pipefail
          trap 'docker compose -p "$COMPOSE_PROJECT_NAME" -f docker-compose.yml -f docker-compose.ci.yml down --volumes --remove-orphans --rmi local || true' EXIT

          docker compose -p "$COMPOSE_PROJECT_NAME" -f docker-compose.yml -f docker-compose.ci.yml \
            up -d --build --wait --wait-timeout 180 \
            postgres task-service status-service
          task_container="$(docker compose -p "$COMPOSE_PROJECT_NAME" \
            -f docker-compose.yml -f docker-compose.ci.yml ps -q task-service)"
          docker cp "$WORKSPACE/tests/integration/test_api_flow.py" "$task_container:/tmp/test_api_flow.py"
          docker compose -p "$COMPOSE_PROJECT_NAME" -f docker-compose.yml -f docker-compose.ci.yml exec -T \
            -e TASK_SERVICE_URL=http://task-service:8000 \
            -e STATUS_SERVICE_URL=http://status-service:8001 \
            task-service pytest -q /tmp/test_api_flow.py
        '''
      }
    }

    stage('Confirm Merged PR') {
      when {
        expression { env.IS_PULL_REQUEST != 'true' && env.SKIP_PIPELINE != 'true' }
      }
      steps {
        withCredentials([string(credentialsId: 'github-api-token', variable: 'GH_API_TOKEN')]) {
          script {
            if (env.BRANCH_NAME_SAFE == 'dev') {
              env.PUBLISH_ALLOWED = 'true'
              echo 'Direct push to dev allowed; publishing enabled.'
              return
            }
            env.PUBLISH_ALLOWED = sh(
              script: '''#!/bin/bash
                set -euo pipefail
                remote_url="$(git remote get-url origin)"
                repo_slug="$(python3 -c 'import re, sys; match = re.fullmatch(r"https://github[.]com/([^/]+/[^/]+?)(?:[.]git)?", sys.argv[1]); print(match.group(1) if match else "")' "$remote_url")"
                if [[ -z "$repo_slug" ]]; then
                  echo "Expected an HTTPS GitHub origin URL." >&2
                  exit 1
                fi

                curl --fail --silent --show-error \
                  -H "Accept: application/vnd.github+json" \
                  -H "Authorization: Bearer ${GH_API_TOKEN}" \
                  -H "X-GitHub-Api-Version: 2022-11-28" \
                  "https://api.github.com/repos/${repo_slug}/commits/${GIT_SHA}/pulls" |
                  python3 -c 'import json, sys; target = sys.argv[1]; prs = json.load(sys.stdin); print(str(any(pr.get("merged_at") and pr.get("base", {}).get("ref") == target for pr in prs)).lower())' \
                    "$BRANCH_NAME_SAFE"
              ''',
              returnStdout: true
            ).trim()
            if (env.PUBLISH_ALLOWED != 'true') {
              echo 'This commit is not associated with a merged PR to the target branch; publishing is skipped.'
            }
          }
        }
      }
    }

    stage('Build Images') {
      when {
        expression { env.PUBLISH_ALLOWED == 'true' }
      }
      steps {
        script {
          withCredentials([usernamePassword(
            credentialsId: 'dockerhub',
            usernameVariable: 'DH_USER',
            passwordVariable: 'DH_PASS'
          )]) {
            def dockerHubUser = env.DH_USER?.trim()
            if (!dockerHubUser || !(dockerHubUser ==~ /[a-z0-9][a-z0-9._-]*/)) {
              error('Set a valid Docker Hub namespace in Jenkins credential "dockerhub".')
            }
            env.IMAGE_TASK_SERVICE = "${dockerHubUser}/taskpulse-task-service"
            env.IMAGE_STATUS_SERVICE = "${dockerHubUser}/taskpulse-status-service"
            env.IMAGE_TASK_UI = "${dockerHubUser}/taskpulse-task-ui"
          }
        }
        sh """#!/bin/bash
          set -euo pipefail
          docker build -t ${env.IMAGE_TASK_SERVICE}:${env.IMAGE_TAG} services/task-service
          docker build -t ${env.IMAGE_STATUS_SERVICE}:${env.IMAGE_TAG} services/status-service
          docker build -t ${env.IMAGE_TASK_UI}:${env.IMAGE_TAG} services/task-ui
        """
      }
    }

    stage('Image Scan (Trivy)') {
      when {
        expression { env.PUBLISH_ALLOWED == 'true' }
      }
      steps {
        sh """#!/bin/bash
          set -euo pipefail
          trivy image --exit-code 1 --severity CRITICAL,HIGH --ignore-unfixed ${env.IMAGE_TASK_SERVICE}:${env.IMAGE_TAG}
          trivy image --exit-code 1 --severity CRITICAL,HIGH --ignore-unfixed ${env.IMAGE_STATUS_SERVICE}:${env.IMAGE_TAG}
          trivy image --exit-code 1 --severity CRITICAL,HIGH --ignore-unfixed ${env.IMAGE_TASK_UI}:${env.IMAGE_TAG}
        """
      }
    }

    stage('Push Images') {
      when {
        expression { env.PUBLISH_ALLOWED == 'true' }
      }
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'dockerhub',
          usernameVariable: 'DH_USER',
          passwordVariable: 'DH_PASS'
        )]) {
          sh """#!/bin/bash
            set -euo pipefail
            trap 'docker logout >/dev/null 2>&1 || true' EXIT
            echo "\$DH_PASS" | docker login -u "\$DH_USER" --password-stdin
            docker push ${env.IMAGE_TASK_SERVICE}:${env.IMAGE_TAG}
            docker push ${env.IMAGE_STATUS_SERVICE}:${env.IMAGE_TAG}
            docker push ${env.IMAGE_TASK_UI}:${env.IMAGE_TAG}
          """
        }
      }
    }

    stage('Update GitOps Manifests') {
      when {
        expression { env.PUBLISH_ALLOWED == 'true' }
      }
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'git-credentials',
          usernameVariable: 'GIT_USER',
          passwordVariable: 'GIT_PASS'
        )]) {
          sh """#!/bin/bash
            set -euo pipefail

            if ! command -v kustomize >/dev/null 2>&1; then
              curl -fsSL "https://raw.githubusercontent.com/kubernetes-sigs/kustomize/master/hack/install_kustomize.sh" | bash
              mkdir -p "\$HOME/.local/bin"
              mv kustomize "\$HOME/.local/bin/kustomize"
              export PATH="\$HOME/.local/bin:\$PATH"
            fi

            cd ${env.OVERLAY_DIR}
            kustomize edit set image \\
              taskpulse-task-service=${env.IMAGE_TASK_SERVICE}:${env.IMAGE_TAG} \\
              taskpulse-status-service=${env.IMAGE_STATUS_SERVICE}:${env.IMAGE_TAG} \\
              taskpulse-task-ui=${env.IMAGE_TASK_UI}:${env.IMAGE_TAG}
            cd "\${WORKSPACE}"

            git config user.email "jenkins@taskpulse.local"
            git config user.name "Jenkins CI"

            if git diff --quiet -- ${env.OVERLAY_DIR}/kustomization.yaml; then
              echo "No GitOps image tag changes to commit."
              exit 0
            fi

            git add ${env.OVERLAY_DIR}/kustomization.yaml
            git commit -m "ci: deploy ${env.ENV_NAME} images ${env.IMAGE_TAG} [skip jenkins]"

            ORIGIN_URL=\$(git config --get remote.origin.url)
            case "\$ORIGIN_URL" in
              https://*)
                ;;
              *)
                echo "Expected an HTTPS Git remote so Jenkins credentials can be used safely." >&2
                exit 1
                ;;
            esac

            ASKPASS=\$(mktemp)
            trap 'rm -f "\$ASKPASS"' EXIT
            printf '%s\\n' \\
              '#!/bin/sh' \\
              'case "\$1" in' \\
              '  *Username*) printf "%s\\n" "\$GIT_USER" ;;' \\
              '  *Password*) printf "%s\\n" "\$GIT_PASS" ;;' \\
              '  *) exit 1 ;;' \\
              'esac' > "\$ASKPASS"
            chmod 0700 "\$ASKPASS"
            GIT_ASKPASS="\$ASKPASS" GIT_TERMINAL_PROMPT=0 git push origin "HEAD:${env.BRANCH_NAME_SAFE}"
          """
        }
      }
    }

    stage('Docker Hub Retention') {
      when {
        expression { env.PUBLISH_ALLOWED == 'true' }
      }
      steps {
        // A cleanup failure must not fail a release that has already been published.
        catchError(buildResult: 'SUCCESS', stageResult: 'UNSTABLE') {
          withCredentials([
            usernamePassword(credentialsId: 'dockerhub', usernameVariable: 'DH_USER', passwordVariable: 'DH_PASS'),
            string(credentialsId: 'github-api-token', variable: 'GH_API_TOKEN'),
            file(credentialsId: 'dockerhub-cleanup-kubeconfig', variable: 'KUBECONFIG')
          ]) {
            sh 'python3 infra/scripts/dockerhub_cleanup.py'
          }
        }
      }
    }
  }

  post {
    always {
      script {
        if (env.IMAGE_TASK_SERVICE) {
          sh "docker rmi ${env.IMAGE_TASK_SERVICE}:${env.IMAGE_TAG} ${env.IMAGE_STATUS_SERVICE}:${env.IMAGE_TAG} ${env.IMAGE_TASK_UI}:${env.IMAGE_TAG} || true"
        }
      }
      sh 'docker image prune -f || true'
      sh 'docker builder prune -f --filter until=168h || true'
      cleanWs(deleteDirs: true, notFailBuild: true)
    }
  }
}
