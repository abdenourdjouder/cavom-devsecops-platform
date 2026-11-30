
#!/bin/sh
set -eu
umask 077

: "${CI_JOB_TOKEN:?Missing CI_JOB_TOKEN}"
: "${CI_PROJECT_PATH:?Missing CI_PROJECT_PATH}"
: "${CI_COMMIT_SHA:?Missing CI_COMMIT_SHA}"
: "${SONAR_TOKEN_FRONTEND:?Missing SONAR_TOKEN_FRONTEND}"
: "${CI_JOB_ID:?Missing CI_JOB_ID}"

NAMESPACE="sonarqube"
SECRET_NAME="sonarqube-ci-frontend-${CI_JOB_ID}"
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

printf 'CI_JOB_TOKEN=%s\nSONAR_TOKEN=%s\n' \
  "$CI_JOB_TOKEN" "$SONAR_TOKEN_FRONTEND" > "$TMP_DIR/secret.env"

kubectl create secret generic "$SECRET_NAME" \
  --namespace "$NAMESPACE" \
  --from-env-file="$TMP_DIR/secret.env"

sed \
  -e "s|sonarqube-ci-frontend|$SECRET_NAME|g" \
  -e "s|__CI_PROJECT_PATH__|$CI_PROJECT_PATH|g" \
  -e "s|__CI_COMMIT_SHA__|$CI_COMMIT_SHA|g" \
  infrastructure/kubernetes/sonarqube/frontend-job.yaml \
  > "$TMP_DIR/frontend-job.yaml"

JOB_NAME="$(kubectl create -f "$TMP_DIR/frontend-job.yaml" \
  -o jsonpath='{.metadata.name}')"

echo "SonarQube Frontend Job: $JOB_NAME"

if kubectl wait \
  --for=condition=complete \
  "job/$JOB_NAME" \
  -n "$NAMESPACE" \
  --timeout=20m; then
  echo "Frontend SonarQube analysis completed successfully."
else
  echo "Frontend SonarQube analysis failed."
  kubectl describe job "$JOB_NAME" -n "$NAMESPACE" || true
  exit 1
fi
