// TaskPulse Mini — CI / DevSecOps pipeline (Milestone 5)
// Branches: uat -> overlays/uat ; main -> overlays/prod
// Credentials (Jenkins): dockerhub (Username/Password), git-credentials (Username/Password)

pipeline {
  agent any

  options {
    timestamps()
    disableConcurrentBuilds()
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  environment {
    // Replace with your Docker Hub username before first run.
    DOCKERHUB_USER = 'DOCKERHUB_USER'
    IMAGE_TASK_SERVICE = "${DOCKERHUB_USER}/taskpulse-task-service"
    IMAGE_STATUS_SERVICE = "${DOCKERHUB_USER}/taskpulse-status-service"
    IMAGE_TASK_UI = "${DOCKERHUB_USER}/taskpulse-task-ui"
  }

  stages {
    stage('Checkout') {
      steps {
        checkout scm
        script {
          env.GIT_SHA = sh(script: 'git rev-parse --short=12 HEAD', returnStdout: true).trim()
          env.BRANCH_NAME_SAFE = env.BRANCH_NAME ?: sh(script: 'git rev-parse --abbrev-ref HEAD', returnStdout: true).trim()

          if (!(env.BRANCH_NAME_SAFE in ['uat', 'main'])) {
            error("Unsupported branch '${env.BRANCH_NAME_SAFE}'. Only 'uat' and 'main' are allowed.")
          }

          env.ENV_NAME = (env.BRANCH_NAME_SAFE == 'main') ? 'prod' : 'uat'
          env.IMAGE_TAG = "${env.ENV_NAME}-${env.GIT_SHA}"
          env.OVERLAY_DIR = "infra/gitops/overlays/${env.ENV_NAME}"
          echo "Branch=${env.BRANCH_NAME_SAFE} env=${env.ENV_NAME} tag=${env.IMAGE_TAG}"
        }
      }
    }

    stage('Secret Scan (Gitleaks)') {
      steps {
        sh 'gitleaks detect --source . --config .gitleaks.toml --verbose --redact'
      }
    }

    stage('Unit Tests') {
      parallel {
        stage('task-service') {
          steps {
            dir('services/task-service') {
              sh '''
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
              sh '''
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
      steps {
        sh """
          set -euo pipefail
          docker build -t ${IMAGE_TASK_SERVICE}:${IMAGE_TAG} services/task-service
          docker build -t ${IMAGE_STATUS_SERVICE}:${IMAGE_TAG} services/status-service
          docker build -t ${IMAGE_TASK_UI}:${IMAGE_TAG} services/task-ui
        """
      }
    }

    stage('Image Scan (Trivy)') {
      steps {
        sh """
          set -euo pipefail
          trivy image --exit-code 1 --severity CRITICAL,HIGH --ignore-unfixed ${IMAGE_TASK_SERVICE}:${IMAGE_TAG}
          trivy image --exit-code 1 --severity CRITICAL,HIGH --ignore-unfixed ${IMAGE_STATUS_SERVICE}:${IMAGE_TAG}
          trivy image --exit-code 1 --severity CRITICAL,HIGH --ignore-unfixed ${IMAGE_TASK_UI}:${IMAGE_TAG}
        """
      }
    }

    stage('Push Images') {
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'dockerhub',
          usernameVariable: 'DH_USER',
          passwordVariable: 'DH_PASS'
        )]) {
          sh """
            set -euo pipefail
            echo "\$DH_PASS" | docker login -u "\$DH_USER" --password-stdin
            docker push ${IMAGE_TASK_SERVICE}:${IMAGE_TAG}
            docker push ${IMAGE_STATUS_SERVICE}:${IMAGE_TAG}
            docker push ${IMAGE_TASK_UI}:${IMAGE_TAG}
            docker logout
          """
        }
      }
    }

    stage('Update GitOps Manifests') {
      steps {
        withCredentials([usernamePassword(
          credentialsId: 'git-credentials',
          usernameVariable: 'GIT_USER',
          passwordVariable: 'GIT_PASS'
        )]) {
          sh """
            set -euo pipefail

            if ! command -v kustomize >/dev/null 2>&1; then
              curl -s "https://raw.githubusercontent.com/kubernetes-sigs/kustomize/master/hack/install_kustomize.sh" | bash
              sudo mv kustomize /usr/local/bin/kustomize
            fi

            cd ${OVERLAY_DIR}
            kustomize edit set image \\
              taskpulse-task-service=${IMAGE_TASK_SERVICE}:${IMAGE_TAG} \\
              taskpulse-status-service=${IMAGE_STATUS_SERVICE}:${IMAGE_TAG} \\
              taskpulse-task-ui=${IMAGE_TASK_UI}:${IMAGE_TAG}
            cd "\${WORKSPACE}"

            git config user.email "jenkins@taskpulse.local"
            git config user.name "Jenkins CI"

            if git diff --quiet -- ${OVERLAY_DIR}/kustomization.yaml; then
              echo "No GitOps image tag changes to commit."
              exit 0
            fi

            git add ${OVERLAY_DIR}/kustomization.yaml
            git commit -m "ci: deploy ${ENV_NAME} images ${IMAGE_TAG}"

            ORIGIN_URL=\$(git config --get remote.origin.url)
            case "\$ORIGIN_URL" in
              https://*)
                AUTH_URL=\$(echo "\$ORIGIN_URL" | sed "s#https://#https://\${GIT_USER}:\${GIT_PASS}@#")
                ;;
              git@*)
                AUTH_URL=\$(echo "\$ORIGIN_URL" | sed -E "s#git@([^:]+):(.+)#https://\${GIT_USER}:\${GIT_PASS}@\\1/\\2#")
                ;;
              *)
                echo "Unsupported git remote URL: \$ORIGIN_URL" >&2
                exit 1
                ;;
            esac

            git push "\$AUTH_URL" "HEAD:${BRANCH_NAME_SAFE}"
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
