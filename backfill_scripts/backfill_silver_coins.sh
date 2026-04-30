#!/usr/bin/env bash
set -euo pipefail

show_usage() {
  cat << EOF
Usage: $0 <environment> <start-date> <end-date>

Environments:
  dev        lakehouse-dev namespace
  staging    lakehouse-staging namespace
  prod       lakehouse-prod namespace

Dates must use YYYY-MM-DD format.

Examples:
  $0 dev 2026-04-01 2026-04-15
  NAMESPACE=lakehouse-dev $0 custom 2026-04-01 2026-04-15
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_usage
  exit 0
fi

ENVIRONMENT="${1:-}"
BACKFILL_START_DATE="${2:-}"
BACKFILL_END_DATE="${3:-}"

if [[ -z "$ENVIRONMENT" || -z "$BACKFILL_START_DATE" || -z "$BACKFILL_END_DATE" ]]; then
  show_usage
  exit 1
fi

case "$ENVIRONMENT" in
  dev)
    NAMESPACE="${NAMESPACE:-lakehouse-dev}"
    ;;
  staging)
    NAMESPACE="${NAMESPACE:-lakehouse-staging}"
    ;;
  prod)
    NAMESPACE="${NAMESPACE:-lakehouse-prod}"
    ;;
  custom)
    if [[ -z "${NAMESPACE:-}" ]]; then
      echo "NAMESPACE must be set when environment is custom" >&2
      exit 1
    fi
    ;;
  *)
    echo "Invalid environment: $ENVIRONMENT" >&2
    show_usage
    exit 1
    ;;
esac

if [[ ! "$BACKFILL_START_DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
  echo "Invalid start date: $BACKFILL_START_DATE" >&2
  exit 1
fi

if [[ ! "$BACKFILL_END_DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
  echo "Invalid end date: $BACKFILL_END_DATE" >&2
  exit 1
fi

SCHEDULER_POD="$(
  kubectl get pods -n "$NAMESPACE" \
    --field-selector=status.phase=Running \
    -o jsonpath='{range .items[?(@.metadata.labels.component=="scheduler")]}{.metadata.name}{"\n"}{end}' \
    | grep 'airflow-scheduler' \
    | head -n 1 \
    || true
)"

if [[ -z "$SCHEDULER_POD" ]]; then
  SCHEDULER_POD="$(
    kubectl get pods -n "$NAMESPACE" \
      --field-selector=status.phase=Running \
      -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
      | grep 'airflow-scheduler' \
      | head -n 1 \
      || true
  )"
fi

if [[ -z "$SCHEDULER_POD" ]]; then
  echo "Could not find a running pod matching airflow-scheduler in namespace $NAMESPACE" >&2
  exit 1
fi

CONF="{\"backfill_start_date\": \"$BACKFILL_START_DATE\", \"backfill_end_date\": \"$BACKFILL_END_DATE\"}"

echo "Triggering coins_silver_backfill in namespace $NAMESPACE using pod $SCHEDULER_POD"
echo "Backfill range: $BACKFILL_START_DATE to $BACKFILL_END_DATE"

kubectl exec -n "$NAMESPACE" "$SCHEDULER_POD" -- \
  airflow dags unpause coins_silver_backfill

kubectl exec -n "$NAMESPACE" "$SCHEDULER_POD" -- \
  airflow dags trigger coins_silver_backfill \
  --conf "$CONF"

kubectl exec -n "$NAMESPACE" "$SCHEDULER_POD" -- \
  airflow dags list-runs -d coins_silver_backfill
