// TaskPulse Mini — CI / DevSecOps pipeline (Milestone 5)
// Branches: dev -> overlays/uat ; main -> overlays/prod
// Credentials (Jenkins): dockerhub (Username/Password), git-credentials (Username/Password)

pipeline {
  agent any

  options {
    timestamps()
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  stages {
    stage('Checkout') {
      steps {
        checkout scm
        script {
          env.GIT_SHA = sh(script: 'git rev-parse --short=12 HEAD', returnStdout: true).trim()
          env.BRANCH_NAME_SAFE = env.BRANCH_NAME ?: sh(script: 'git rev-parse --abbrev-ref HEAD', returnStdout: true).trim()
          env.GIT_COMMIT_SUBJECT = sh(script: 'git log -1 --format=%s', returnStdout: true).trim()

          if (!(env.BRANCH_NAME_SAFE in ['dev', 'main'])) {
            error("Unsupported branch '${env.BRANCH_NAME_SAFE}'. Only 'dev' and 'main' are allowed.")
          }

          env.ENV_NAME = (env.BRANCH_NAME_SAFE == 'main') ? 'prod' : 'uat'
          env.IMAGE_TAG = "${env.ENV_NAME}-${env.GIT_SHA}"
          env.OVERLAY_DIR = "infra/gitops/overlays/${env.ENV_NAME}"

          if (env.GIT_COMMIT_SUBJECT.contains('[skip ci]')) {
            env.SKIP_PIPELINE = 'true'
            echo 'Skipping CI-generated GitOps commit.'
          } else {
            env.SKIP_PIPELINE = 'false'
            withCredentials([usernamePassword(
              credentialsId: 'dockerhub',
              usernameVariable: 'DH_USER',
              passwordVariable: 'DH_PASS'
            )]) {
              def dockerHubUser = env.DH_USER?.trim()
              if (!dockerHubUser || dockerHubUser == 'DOCKERHUB_USER') {
                error('Set the Docker Hub username in Jenkins credential "dockerhub".')
              }
              env.IMAGE_TASK_SERVICE = "${dockerHubUser}/taskpulse-task-service"
              env.IMAGE_STATUS_SERVICE = "${dockerHubUser}/taskpulse-status-service"
              env.IMAGE_TASK_UI = "${dockerHubUser}/taskpulse-task-ui"
            }
          }

          echo "Branch=${env.BRANCH_NAME_SAFE} env=${env.ENV_NAME} tag=${env.IMAGE_TAG}"
        }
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
      }
    }

    stage('Build Images') {
      when {
        expression { env.SKIP_PIPELINE != 'true' }
      }
      steps {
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
        expression { env.SKIP_PIPELINE != 'true' }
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
        expression { env.SKIP_PIPELINE != 'true' }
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
        expression { env.SKIP_PIPELINE != 'true' }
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
            git commit -m "ci: deploy ${env.ENV_NAME} images ${env.IMAGE_TAG} [skip ci]"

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
  }

  post {
    always {
      sh 'docker image prune -f || true'
      cleanWs(deleteDirs: true, notFailBuild: true)
    }
  }
}
