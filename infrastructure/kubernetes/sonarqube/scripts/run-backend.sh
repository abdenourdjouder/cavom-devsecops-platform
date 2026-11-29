#!/bin/sh
set -eu
umask 077

: "${CI_JOB_TOKEN:?Missing CI_JOB_TOKEN}"
: "${CI_PROJECT_PATH:?Missing CI_PROJECT_PATH}"
: "${CI_COMMIT_SHA:?Missing CI_COMMIT_SHA}"
: "${SONAR_TOKEN_BACKEND:?Missing SONAR_TOKEN_BACKEND}"
: "${CI_JOB_ID:?Missing CI_JOB_ID}"

NAMESPACE="sonarqube"
SECRET_NAME="sonarqube-ci-backend-${CI_JOB_ID}"
TMP_DIR="$(mktemp -d)"
JOB_NAME=""

cleanup() {
  if [ -n "$JOB_NAME" ]; then
    kubectl logs -n "$NAMESPACE" "job/$JOB_NAME" \
      --all-containers=true || true
    kubectl delete job "$JOB_NAME" -n "$NAMESPACE" \
      --ignore-not-found=true
  fi

  kubectl delete secret "$SECRET_NAME" -n "$NAMESPACE" \
    --ignore-not-found=true

  rm -rf "$TMP_DIR"
}

trap cleanup EXIT

# Create a temporary environment file for the Kubernetes Secret.
printf 'CI_JOB_TOKEN=%s\nSONAR_TOKEN=%s\n' \
  "$CI_JOB_TOKEN" "$SONAR_TOKEN_BACKEND" > "$TMP_DIR/secret.env"

kubectl create secret generic "$SECRET_NAME" \
  --namespace "$NAMESPACE" \
  --from-env-file="$TMP_DIR/secret.env"

# Inject the pipeline metadata and unique Secret name.
sed \
  -e "s|sonarqube-ci-backend|$SECRET_NAME|g" \
  -e "s|__CI_PROJECT_PATH__|$CI_PROJECT_PATH|g" \
  -e "s|__CI_COMMIT_SHA__|$CI_COMMIT_SHA|g" \
  infrastructure/kubernetes/sonarqube/backend-job.yaml \
  > "$TMP_DIR/backend-job.yaml"

# Create the Kubernetes Job.
JOB_NAME="$(kubectl create -f "$TMP_DIR/backend-job.yaml" \
  -o jsonpath='{.metadata.name}')"

echo "SonarQube Backend Job: $JOB_NAME"

# Wait for completion.
if kubectl wait \
  --for=condition=complete \
  "job/$JOB_NAME" \
  -n "$NAMESPACE" \
  --timeout=20m; then
  echo "Backend SonarQube analysis completed successfully."
else
  echo "Backend SonarQube analysis failed."
  kubectl describe job "$JOB_NAME" -n "$NAMESPACE" || true
  exit 1
fi