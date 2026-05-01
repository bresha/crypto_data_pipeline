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
SKIP_AIRFLOW_DAG_RUN="${SKIP_AIRFLOW_DAG_RUN:-false}"
SKIP_SUPERSET_IMPORT="${SKIP_SUPERSET_IMPORT:-false}"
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
SUPERSET_DATASOURCES_EXPORT="${SUPERSET_DATASOURCES_EXPORT:-exports/datasources_export.zip}"
SUPERSET_DASHBOARDS_EXPORT="${SUPERSET_DASHBOARDS_EXPORT:-exports/dashboard_export.zip}"
SUPERSET_IMPORT_USER="${SUPERSET_IMPORT_USER:-}"
AIRFLOW_DAG_ID="${AIRFLOW_DAG_ID:-coins_pipeline}"
AIRFLOW_DAG_RUN_TIMEOUT_SECONDS="${AIRFLOW_DAG_RUN_TIMEOUT_SECONDS:-1800}"
AIRFLOW_DAG_RUN_POLL_SECONDS="${AIRFLOW_DAG_RUN_POLL_SECONDS:-15}"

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

get_superset_pod() {
  kubectl get pods \
    --namespace "$NAMESPACE" \
    --selector "app.kubernetes.io/name=superset,app.kubernetes.io/instance=$RELEASE,app.kubernetes.io/component=bi" \
    --field-selector status.phase=Running \
    --output jsonpath='{.items[0].metadata.name}'
}

get_airflow_scheduler_pod() {
  kubectl get pods \
    --namespace "$NAMESPACE" \
    --selector "app.kubernetes.io/name=airflow,app.kubernetes.io/instance=$RELEASE,app.kubernetes.io/component=scheduler" \
    --field-selector status.phase=Running \
    --output jsonpath='{.items[0].metadata.name}'
}

get_airflow_dag_run_state() {
  local airflow_pod="$1"
  local dag_id="$2"
  local run_id="$3"

  kubectl exec \
    --namespace "$NAMESPACE" \
    "$airflow_pod" \
    --container airflow-scheduler \
    -- python -c '
import sys

from airflow.models.dagrun import DagRun
from airflow.utils.session import create_session

dag_id = sys.argv[1]
run_id = sys.argv[2]

with create_session() as session:
    dag_run = (
        session.query(DagRun)
        .filter(DagRun.dag_id == dag_id, DagRun.run_id == run_id)
        .one_or_none()
    )
    print(dag_run.state if dag_run else "missing")
' "$dag_id" "$run_id"
}

get_airflow_active_dag_run() {
  local airflow_pod="$1"
  local dag_id="$2"

  kubectl exec \
    --namespace "$NAMESPACE" \
    "$airflow_pod" \
    --container airflow-scheduler \
    -- python -c '
import sys

from airflow.models.dagrun import DagRun
from airflow.utils.session import create_session

dag_id = sys.argv[1]

with create_session() as session:
    dag_run = (
        session.query(DagRun)
        .filter(DagRun.dag_id == dag_id, DagRun.state.in_(("queued", "running")))
        .order_by(DagRun.execution_date.desc())
        .first()
    )
    if dag_run:
        print(f"{dag_run.run_id}\t{dag_run.state}")
' "$dag_id"
}

get_airflow_successful_dag_run_today() {
  local airflow_pod="$1"
  local dag_id="$2"

  kubectl exec \
    --namespace "$NAMESPACE" \
    "$airflow_pod" \
    --container airflow-scheduler \
    -- python -c '
import sys

from airflow.models.dagrun import DagRun
from airflow.utils import timezone
from airflow.utils.session import create_session

dag_id = sys.argv[1]
today = timezone.utcnow().date()

with create_session() as session:
    dag_runs = (
        session.query(DagRun)
        .filter(DagRun.dag_id == dag_id, DagRun.state == "success")
        .order_by(DagRun.execution_date.desc())
        .all()
    )
    for dag_run in dag_runs:
        completed_at = dag_run.end_date or dag_run.execution_date
        if completed_at and completed_at.date() == today:
            print(f"{dag_run.run_id}\t{dag_run.state}")
            break
' "$dag_id"
}

run_airflow_dag() {
  print_header "Airflow DAG Run"

  kubectl rollout status "deployment/$RELEASE-airflow-scheduler" \
    --namespace "$NAMESPACE" \
    --timeout=300s

  kubectl wait pod \
    --namespace "$NAMESPACE" \
    --selector "app.kubernetes.io/name=airflow,app.kubernetes.io/instance=$RELEASE,app.kubernetes.io/component=scheduler" \
    --for=condition=Ready \
    --timeout=300s

  local airflow_pod
  airflow_pod="$(get_airflow_scheduler_pod)"

  if [[ -z "$airflow_pod" ]]; then
    print_error "Could not find a running Airflow scheduler pod in namespace $NAMESPACE"
    exit 1
  fi

  print_warning "Using Airflow scheduler pod: $airflow_pod"

  local dag_found=false
  for _ in {1..60}; do
    if kubectl exec \
      --namespace "$NAMESPACE" \
      "$airflow_pod" \
      --container airflow-scheduler \
      -- airflow dags list | grep -q "$AIRFLOW_DAG_ID"; then
      dag_found=true
      break
    fi
    sleep 5
  done

  if [[ "$dag_found" != "true" ]]; then
    print_error "Airflow DAG not found after waiting: $AIRFLOW_DAG_ID"
    exit 1
  fi

  local run_id
  run_id="k8s_init_${ENVIRONMENT}_$(date -u +%Y%m%dT%H%M%SZ)"

  kubectl exec \
    --namespace "$NAMESPACE" \
    "$airflow_pod" \
    --container airflow-scheduler \
    -- airflow dags unpause "$AIRFLOW_DAG_ID"

  local active_run
  active_run="$(get_airflow_active_dag_run "$airflow_pod" "$AIRFLOW_DAG_ID" | tail -n 1)"

  if [[ -n "$active_run" ]]; then
    run_id="$(awk '{print $1}' <<< "$active_run")"
    local active_state
    active_state="$(awk '{print $2}' <<< "$active_run")"
    print_warning "Airflow DAG already active: $AIRFLOW_DAG_ID / $run_id ($active_state)"
  else
    local successful_run_today
    successful_run_today="$(get_airflow_successful_dag_run_today "$airflow_pod" "$AIRFLOW_DAG_ID" | tail -n 1)"

    if [[ -n "$successful_run_today" ]]; then
      run_id="$(awk '{print $1}' <<< "$successful_run_today")"
      print_success "Airflow DAG already completed today: $AIRFLOW_DAG_ID / $run_id"
      return
    fi

    kubectl exec \
      --namespace "$NAMESPACE" \
      "$airflow_pod" \
      --container airflow-scheduler \
      -- airflow dags trigger "$AIRFLOW_DAG_ID" --run-id "$run_id"

    print_warning "Triggered Airflow DAG run: $AIRFLOW_DAG_ID / $run_id"
  fi

  local deadline
  deadline=$((SECONDS + AIRFLOW_DAG_RUN_TIMEOUT_SECONDS))
  local state="missing"

  while (( SECONDS < deadline )); do
    state="$(get_airflow_dag_run_state "$airflow_pod" "$AIRFLOW_DAG_ID" "$run_id" | tail -n 1)"
    case "$state" in
      success)
        print_success "Airflow DAG run finished successfully: $run_id"
        return
        ;;
      failed)
        print_error "Airflow DAG run failed: $run_id"
        exit 1
        ;;
      queued|running|scheduled|missing)
        print_warning "Airflow DAG run state: $state"
        ;;
      *)
        print_warning "Airflow DAG run state: $state"
        ;;
    esac
    sleep "$AIRFLOW_DAG_RUN_POLL_SECONDS"
  done

  print_error "Timed out waiting for Airflow DAG run: $run_id"
  exit 1
}

prepare_superset_import_bundle() {
  local source_zip="$1"
  local output_zip="$2"
  local trino_sqlalchemy_uri="$3"
  local work_dir="$4"
  local bundle_dir="$work_dir/bundle"

  mkdir -p "$bundle_dir"
  unzip -q "$source_zip" -d "$bundle_dir"

  while IFS= read -r database_config; do
    local tmp_config="${database_config}.tmp"
    awk -v uri="$trino_sqlalchemy_uri" '
      /^sqlalchemy_uri:/ {
        print "sqlalchemy_uri: " uri
        next
      }
      { print }
    ' "$database_config" > "$tmp_config"
    mv "$tmp_config" "$database_config"
  done < <(find "$bundle_dir" -path "*/databases/*.yaml" -type f)

  (
    cd "$bundle_dir"
    zip -qr "$output_zip" .
  )
}

import_superset_assets() {
  if [[ ! -f "$SUPERSET_DATASOURCES_EXPORT" ]]; then
    print_warning "Superset datasources export not found: $SUPERSET_DATASOURCES_EXPORT"
    print_warning "Skipping Superset asset import"
    return
  fi

  if [[ ! -f "$SUPERSET_DASHBOARDS_EXPORT" ]]; then
    print_warning "Superset dashboards export not found: $SUPERSET_DASHBOARDS_EXPORT"
    print_warning "Skipping Superset asset import"
    return
  fi

  print_header "Superset Asset Import"

  if ! command -v unzip &> /dev/null; then
    print_error "unzip is required to prepare Superset import bundles"
    exit 1
  fi

  if ! command -v zip &> /dev/null; then
    print_error "zip is required to prepare Superset import bundles"
    exit 1
  fi

  kubectl rollout status "deployment/$RELEASE-superset" \
    --namespace "$NAMESPACE" \
    --timeout=300s

  kubectl wait pod \
    --namespace "$NAMESPACE" \
    --selector "app.kubernetes.io/name=superset,app.kubernetes.io/instance=$RELEASE,app.kubernetes.io/component=bi" \
    --for=condition=Ready \
    --timeout=300s

  local superset_pod
  superset_pod="$(get_superset_pod)"

  if [[ -z "$superset_pod" ]]; then
    print_error "Could not find a running Superset pod in namespace $NAMESPACE"
    exit 1
  fi

  print_warning "Using Superset pod: $superset_pod"

  local import_user
  import_user="$SUPERSET_IMPORT_USER"
  if [[ -z "$import_user" ]]; then
    import_user="$(
      kubectl get secret "$SECRET_NAME" \
        --namespace "$NAMESPACE" \
        --output jsonpath='{.data.SUPERSET_ADMIN_USERNAME}' | base64 --decode
    )"
  fi
  if [[ -z "$import_user" ]]; then
    import_user="admin"
  fi

  local trino_sqlalchemy_uri
  trino_sqlalchemy_uri="$(
    kubectl exec \
      --namespace "$NAMESPACE" \
      "$superset_pod" \
      --container superset \
      -- printenv TRINO_SQLALCHEMY_URI
  )"

  if [[ -z "$trino_sqlalchemy_uri" ]]; then
    print_error "Could not read TRINO_SQLALCHEMY_URI from Superset pod"
    exit 1
  fi

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  local patched_datasources_export="$tmp_dir/datasources_export.zip"
  local patched_dashboards_export="$tmp_dir/dashboard_export.zip"

  prepare_superset_import_bundle \
    "$SUPERSET_DATASOURCES_EXPORT" \
    "$patched_datasources_export" \
    "$trino_sqlalchemy_uri" \
    "$tmp_dir/datasources"

  prepare_superset_import_bundle \
    "$SUPERSET_DASHBOARDS_EXPORT" \
    "$patched_dashboards_export" \
    "$trino_sqlalchemy_uri" \
    "$tmp_dir/dashboards"

  kubectl cp \
    "$patched_datasources_export" \
    "$NAMESPACE/$superset_pod:/tmp/datasources_export.zip" \
    --container superset

  kubectl cp \
    "$patched_dashboards_export" \
    "$NAMESPACE/$superset_pod:/tmp/dashboard_export.zip" \
    --container superset

  kubectl exec \
    --namespace "$NAMESPACE" \
    "$superset_pod" \
    --container superset \
    -- superset import-datasources -p /tmp/datasources_export.zip -u "$import_user"

  kubectl exec \
    --namespace "$NAMESPACE" \
    "$superset_pod" \
    --container superset \
    -- superset import-dashboards -p /tmp/dashboard_export.zip -u "$import_user"

  rm -rf "$tmp_dir"
  print_success "Imported Superset datasources and dashboards"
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
  --skip-airflow-dag-run
                      Skip unpausing, triggering, and waiting for Airflow DAG
  --skip-superset-import
                      Skip importing exports/*.zip into Superset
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
    --skip-airflow-dag-run)
      SKIP_AIRFLOW_DAG_RUN=true
      shift
      ;;
    --skip-superset-import)
      SKIP_SUPERSET_IMPORT=true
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
[[ "$SKIP_AIRFLOW_DAG_RUN" == "true" ]] && echo -e "Airflow DAG run: ${YELLOW}SKIPPED${NC}"
[[ "$SKIP_SUPERSET_IMPORT" == "true" ]] && echo -e "Superset import: ${YELLOW}SKIPPED${NC}"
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

  if [[ "$SKIP_AIRFLOW_DAG_RUN" != "true" ]]; then
    run_airflow_dag
  fi

  if [[ "$SKIP_SUPERSET_IMPORT" != "true" ]]; then
    import_superset_assets
  fi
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
