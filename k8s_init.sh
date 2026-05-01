#!/bin/bash
set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Default values
ENVIRONMENT=""
SKIP_DOCKER="${SKIP_DOCKER:-false}"
SKIP_HELM_DEPS="${SKIP_HELM_DEPS:-false}"
SKIP_LOCAL_UPLOAD="${SKIP_LOCAL_UPLOAD:-false}"
DRY_RUN="${DRY_RUN:-false}"

# Configuration
CHART="charts/lakehouse"
SPARK_VERSION=3.5.5
AIRFLOW_VERSION=2.10.4-python3.10
POLARIS_INIT_VERSION=latest
HADOOP_PROFILE=hadoop3
ICEBERG_VERSION=1.8.0
AWS_SDK_BUNDLE_VERSION=2.25.0
DOCKER_CACHE_DIR="docker/cache"

# Functions
print_header() {
  echo -e "${BLUE}=== $1 ===${NC}"
}

print_success() {
  echo -e "${GREEN}✓ $1${NC}"
}

print_warning() {
  echo -e "${YELLOW}⚠ $1${NC}"
}

print_error() {
  echo -e "${RED}✗ $1${NC}"
}

download_if_missing() {
  local url="$1"
  local destination="$2"
  local tmp_destination="${destination}.tmp"

  if [[ -s "$destination" ]]; then
    print_success "Using cached $(basename "$destination")"
    return
  fi

  mkdir -p "$(dirname "$destination")"
  rm -f "$tmp_destination"

  print_warning "Downloading $(basename "$destination")..."
  if command -v curl &> /dev/null; then
    curl -fL "$url" -o "$tmp_destination"
  elif command -v wget &> /dev/null; then
    wget -O "$tmp_destination" "$url"
  else
    print_error "curl or wget is required to download Docker build artifacts"
    exit 1
  fi

  mv "$tmp_destination" "$destination"
  print_success "Cached $(basename "$destination")"
}

prepare_docker_cache() {
  local spark_archive="${DOCKER_CACHE_DIR}/spark/spark-${SPARK_VERSION}-bin-${HADOOP_PROFILE}.tgz"
  local iceberg_runtime_jar="${DOCKER_CACHE_DIR}/jars/iceberg-spark-runtime-3.5_2.12-${ICEBERG_VERSION}.jar"
  local aws_sdk_bundle_jar="${DOCKER_CACHE_DIR}/jars/aws-sdk-bundle-${AWS_SDK_BUNDLE_VERSION}.jar"
  local iceberg_aws_jar="${DOCKER_CACHE_DIR}/jars/iceberg-aws-${ICEBERG_VERSION}.jar"

  print_header "Docker Build Artifacts"
  download_if_missing \
    "https://archive.apache.org/dist/spark/spark-${SPARK_VERSION}/spark-${SPARK_VERSION}-bin-${HADOOP_PROFILE}.tgz" \
    "$spark_archive"
  download_if_missing \
    "https://repo1.maven.org/maven2/org/apache/iceberg/iceberg-spark-runtime-3.5_2.12/${ICEBERG_VERSION}/iceberg-spark-runtime-3.5_2.12-${ICEBERG_VERSION}.jar" \
    "$iceberg_runtime_jar"
  download_if_missing \
    "https://repo1.maven.org/maven2/software/amazon/awssdk/bundle/${AWS_SDK_BUNDLE_VERSION}/bundle-${AWS_SDK_BUNDLE_VERSION}.jar" \
    "$aws_sdk_bundle_jar"
  download_if_missing \
    "https://repo1.maven.org/maven2/org/apache/iceberg/iceberg-aws/${ICEBERG_VERSION}/iceberg-aws-${ICEBERG_VERSION}.jar" \
    "$iceberg_aws_jar"
}

show_usage() {
  cat << EOF
Usage: $0 <environment> [options]

Environments:
  dev        Development environment (lakehouse-dev namespace)
  staging    Staging environment (lakehouse-staging namespace)
  prod       Production environment (lakehouse-prod namespace)

Options:
  --skip-docker       Skip Docker build & push
  --skip-helm-deps    Skip Helm dependency update
  --skip-local-upload Skip uploading local dags/ and src/ to Airflow
  --dry-run          Show what would be deployed (helm dry-run)
  -h, --help         Show this help message

Examples:
  ./k8s_init.sh dev
  ./k8s_init.sh prod --skip-docker
  ./k8s_init.sh staging --dry-run
EOF
}

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    --skip-docker)
      SKIP_DOCKER=true
      shift
      ;;
    --skip-helm-deps)
      SKIP_HELM_DEPS=true
      shift
      ;;
    --skip-local-upload)
      SKIP_LOCAL_UPLOAD=true
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      show_usage
      exit 0
      ;;
    *)
      if [[ -z "$ENVIRONMENT" ]]; then
        ENVIRONMENT="$1"
      else
        print_error "Unknown option: $1"
        show_usage
        exit 1
      fi
      shift
      ;;
  esac
done

# Validate environment
case "$ENVIRONMENT" in
  dev)
    NAMESPACE="lakehouse-dev"
    RELEASE="lakehouse-dev"
    VALUES_FILE="environments/dev/values.yaml"
    ;;
  staging)
    NAMESPACE="lakehouse-staging"
    RELEASE="lakehouse-staging"
    VALUES_FILE="environments/staging/values.yaml"
    ;;
  prod)
    NAMESPACE="lakehouse-prod"
    RELEASE="lakehouse-prod"
    VALUES_FILE="environments/prod/values.yaml"
    ;;
  *)
    print_error "Invalid environment: $ENVIRONMENT"
    show_usage
    exit 1
    ;;
esac

# Validate values file exists
if [[ ! -f "$VALUES_FILE" ]]; then
  print_error "Values file not found: $VALUES_FILE"
  exit 1
fi

# Validate .env file exists
if [[ ! -f ".env" ]]; then
  print_error ".env file not found"
  exit 1
fi

# Print configuration
print_header "Configuration"
echo -e "Environment:     ${GREEN}$ENVIRONMENT${NC}"
echo -e "Namespace:       ${GREEN}$NAMESPACE${NC}"
echo -e "Release:         ${GREEN}$RELEASE${NC}"
echo -e "Values file:     ${GREEN}$VALUES_FILE${NC}"
echo -e "Spark version:   ${GREEN}$SPARK_VERSION${NC}"
echo -e "Airflow version: ${GREEN}$AIRFLOW_VERSION${NC}"
[[ "$SKIP_DOCKER" == "true" ]] && echo -e "Docker:          ${YELLOW}SKIPPED${NC}"
[[ "$SKIP_HELM_DEPS" == "true" ]] && echo -e "Helm deps:       ${YELLOW}SKIPPED${NC}"
[[ "$SKIP_LOCAL_UPLOAD" == "true" ]] && echo -e "Local upload:    ${YELLOW}SKIPPED${NC}"
[[ "$DRY_RUN" == "true" ]] && echo -e "Mode:            ${YELLOW}DRY-RUN${NC}"

# Docker build & push
if [[ "$SKIP_DOCKER" != "true" ]]; then
  prepare_docker_cache

  print_header "Docker Registry & Images"
  
  if ! command -v docker &> /dev/null; then
    print_error "Docker is not installed"
    exit 1
  fi

  print_warning "Initializing local Docker registry..."
  docker ps -a --format '{{.Names}}' | grep -q '^registry$' \
    || docker run -d -p 5000:5000 --name registry registry:2

  docker start registry >/dev/null 2>&1 || true
  print_success "Registry running at localhost:5000"

  print_warning "Building and pushing Spark images..."
  for image in spark-jupyter spark; do
    docker build \
      --build-arg "ICEBERG_VERSION=${ICEBERG_VERSION}" \
      --build-arg "AWS_SDK_BUNDLE_VERSION=${AWS_SDK_BUNDLE_VERSION}" \
      -f "docker/${image}/Dockerfile" \
      -t "${image}:${SPARK_VERSION}" \
      .
    docker tag "${image}:${SPARK_VERSION}" "localhost:5000/${image}:${SPARK_VERSION}"
    docker push "localhost:5000/${image}:${SPARK_VERSION}"
    print_success "Pushed localhost:5000/${image}:${SPARK_VERSION}"
  done

  print_warning "Building and pushing Airflow image..."
  docker build \
    --build-arg "SPARK_VERSION=${SPARK_VERSION}" \
    --build-arg "HADOOP_PROFILE=${HADOOP_PROFILE}" \
    --build-arg "ICEBERG_VERSION=${ICEBERG_VERSION}" \
    --build-arg "AWS_SDK_BUNDLE_VERSION=${AWS_SDK_BUNDLE_VERSION}" \
    -f "docker/airflow/Dockerfile" \
    -t "airflow:${AIRFLOW_VERSION}" \
    .
  docker tag "airflow:${AIRFLOW_VERSION}" "localhost:5000/airflow:${AIRFLOW_VERSION}"
  docker push "localhost:5000/airflow:${AIRFLOW_VERSION}"
  print_success "Pushed localhost:5000/airflow:${AIRFLOW_VERSION}"

  docker build --no-cache -f "docker/polaris-init/Dockerfile" -t "polaris-init:${POLARIS_INIT_VERSION}" .
  docker tag "polaris-init:${POLARIS_INIT_VERSION}" "localhost:5000/polaris-init:${POLARIS_INIT_VERSION}"
  docker push "localhost:5000/polaris-init:${POLARIS_INIT_VERSION}"
  print_success "Pushed localhost:5000/polaris-init:${POLARIS_INIT_VERSION}"
fi

# Helm dependency update
if [[ "$SKIP_HELM_DEPS" != "true" ]]; then
  print_header "Helm Dependencies"
  helm dependency update "$CHART"
  print_success "Dependencies updated"
fi

# Kubernetes namespace
print_header "Kubernetes Setup"
kubectl create namespace "$NAMESPACE" \
  --dry-run=client -o yaml | kubectl apply -f -
print_success "Namespace: $NAMESPACE"

# Kubernetes secrets
if [[ "$ENVIRONMENT" == "prod" ]]; then
  SECRET_NAME="lakehouse-secrets-prod"
else
  SECRET_NAME="lakehouse-secrets"
fi
kubectl create secret generic "$SECRET_NAME" \
  --namespace "$NAMESPACE" \
  --from-env-file=.env \
  --dry-run=client \
  -o yaml | kubectl apply -f -
print_success "Secret: $SECRET_NAME"

AIRFLOW_LOCAL_FILES_CONFIGMAP="${RELEASE}-airflow-local-files"
AIRFLOW_LOCAL_UPLOAD_VERSION=""

if [[ "$SKIP_LOCAL_UPLOAD" != "true" ]]; then
  print_header "Airflow Local Files"

  if ! command -v tar &> /dev/null; then
    print_error "tar is not installed"
    exit 1
  fi

  if ! command -v sha256sum &> /dev/null; then
    print_error "sha256sum is not installed"
    exit 1
  fi

  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT

  if [[ ! -d "dags" ]]; then
    print_error "dags directory not found"
    exit 1
  fi

  if [[ ! -d "src" ]]; then
    print_error "src directory not found"
    exit 1
  fi

  if [[ ! -d "dbt_project" ]]; then
    print_error "dbt_project directory not found"
    exit 1
  fi

  tar -czf "$TMP_DIR/dags.tar.gz" -C dags .
  tar -czf "$TMP_DIR/scripts.tar.gz" -C src .
  tar -czf "$TMP_DIR/dbt_project.tar.gz" -C dbt_project .

  AIRFLOW_LOCAL_UPLOAD_VERSION="$(sha256sum "$TMP_DIR/dags.tar.gz" "$TMP_DIR/scripts.tar.gz" "$TMP_DIR/dbt_project.tar.gz" | sha256sum | awk '{print $1}')"

  kubectl create configmap "$AIRFLOW_LOCAL_FILES_CONFIGMAP" \
    --namespace "$NAMESPACE" \
    --from-file=dags.tar.gz="$TMP_DIR/dags.tar.gz" \
    --from-file=scripts.tar.gz="$TMP_DIR/scripts.tar.gz" \
    --from-file=dbt_project.tar.gz="$TMP_DIR/dbt_project.tar.gz" \
    --dry-run=client \
    -o yaml | kubectl apply -f -

  print_success "Uploaded dags/, src/, and dbt_project/ to ConfigMap: $AIRFLOW_LOCAL_FILES_CONFIGMAP"
  print_success "Local upload version: $AIRFLOW_LOCAL_UPLOAD_VERSION"
fi

# Helm deployment
print_header "Helm Deployment"

kubectl delete job "$RELEASE-airflow-init" \
  --namespace "$NAMESPACE" \
  --ignore-not-found

kubectl delete job "$RELEASE-polaris-init" \
  --namespace "$NAMESPACE" \
  --ignore-not-found

HELM_ARGS=(
  "upgrade" "--install" "$RELEASE"
  "$CHART"
  "--namespace" "$NAMESPACE"
  "--create-namespace"
  "--values" "$VALUES_FILE"
  "--atomic"
  "--timeout" "10m"
)

if [[ "$SKIP_LOCAL_UPLOAD" != "true" ]]; then
  HELM_ARGS+=(
    "--set" "airflow.localUpload.enabled=true"
    "--set" "airflow.localUpload.configMapName=$AIRFLOW_LOCAL_FILES_CONFIGMAP"
    "--set" "airflow.localUpload.version=$AIRFLOW_LOCAL_UPLOAD_VERSION"
  )
fi

if [[ "$DRY_RUN" == "true" ]]; then
  HELM_ARGS+=("--dry-run")
  print_warning "Running in DRY-RUN mode"
fi

helm "${HELM_ARGS[@]}"
print_success "Helm deployment completed"

if [[ "$DRY_RUN" != "true" ]]; then
  print_header "Refreshing Secret Consumers"
  kubectl wait job "$RELEASE-polaris-init" \
    --namespace "$NAMESPACE" \
    --for=condition=complete \
    --timeout=120s

  kubectl rollout restart \
    "deployment/$RELEASE-airflow-scheduler" \
    "deployment/$RELEASE-airflow-webserver" \
    "deployment/$RELEASE-spark-jupyter" \
    "deployment/$RELEASE-spark-master" \
    "deployment/$RELEASE-spark-worker" \
    "deployment/$RELEASE-trino" \
    --namespace "$NAMESPACE"

  kubectl rollout status "deployment/$RELEASE-trino" \
    --namespace "$NAMESPACE" \
    --timeout=180s
  print_success "Secret-consuming deployments refreshed"
fi

# Summary
print_header "Deployment Summary"
echo -e "Environment:    ${GREEN}$ENVIRONMENT${NC}"
echo -e "Namespace:      ${GREEN}$NAMESPACE${NC}"
echo -e "Release:        ${GREEN}$RELEASE${NC}"
echo ""
print_header "Next Steps"
echo "View pods:"
echo "  kubectl get pods -n $NAMESPACE"
echo ""
echo "View logs:"
echo "  kubectl logs -n $NAMESPACE <pod-name>"
echo ""
echo "Port forward to services:"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE-minio 9000:9000"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE-polaris 8181:8181"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE-spark-jupyter 8888:8888"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE-airflow 8080:8080"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE-trino 8081:8080"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE-superset 8088:8088"
print_success "Done!"
