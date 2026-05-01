# Crypto Data Pipeline

Crypto Data Pipeline is a lakehouse-style data project for ingesting cryptocurrency market data from the CoinGecko API, storing it in Apache Iceberg tables, transforming it with dbt, orchestrating the workflow with Airflow, and visualizing the results in Superset.

The project is designed to run on Kubernetes using the Helm charts in this repository. The local stack includes MinIO for object storage, Apache Polaris as the Iceberg REST catalog, Spark for ingestion, Trino for SQL access, Airflow for scheduling, and Superset for dashboards.

## What The Project Does

The pipeline collects daily cryptocurrency market snapshots and builds analytics-ready tables:

1. Fetches coin market data from the CoinGecko `/coins/markets` API.
2. Validates and normalizes the API payload with Pydantic models.
3. Writes raw records into an Iceberg Bronze table: `polaris.coins.bronze_coins`.
4. Uses dbt through Trino to create a cleaned Silver table: `silver_coins`.
5. Uses dbt to create a Gold table: `gold_coin_daily_performance`.
6. Optionally imports Superset datasource and dashboard exports from `exports/`.

The final Gold table contains daily metrics such as price, market cap, volume, market cap rank, volume rank, price-change rank, market cap share, volume share, market cap tier, performance bucket, and a top-10 market-cap flag.

## Architecture

```text
CoinGecko API
    |
    v
Spark ingestion job
    |
    v
Iceberg Bronze table in MinIO, registered in Polaris
    |
    v
dbt models executed through Trino
    |
    v
Silver and Gold Iceberg tables
    |
    v
Superset dashboards
```

Main components:

- `src/crypto_data_pipeline/` contains the Python ingestion, validation, Spark session, and Iceberg load code.
- `dbt_project/` contains dbt models, sources, tests, and Trino profile configuration.
- `dags/` contains Airflow DAGs for the daily pipeline and Silver/Gold backfills.
- `charts/` contains Helm charts for the lakehouse services.
- `environments/` contains environment-specific Helm values for `dev`, `staging`, and `prod`.
- `k8s_init.sh` builds images, deploys the stack, uploads DAG/dbt/source files, triggers Airflow, and imports Superset assets.

## Data Layers

### Bronze

`bronze_coins` stores raw market records loaded by Spark. It keeps fields such as coin id, symbol, name, USD price, market cap, 24-hour volume, 24-hour price change, 24-hour price-change percentage, and source update timestamp.

### Silver

`silver_coins` cleans and deduplicates Bronze records. It keeps one row per `coin_id` and `snapshot_date`, lowercases symbols, casts numeric values, and supports incremental dbt merges with a configurable lookback window.

### Gold

`gold_coin_daily_performance` adds analytics fields:

- daily ranks by market cap, volume, and price-change percentage
- market cap and volume share
- market cap tier: `large_cap`, `mid_cap`, or `small_cap`
- performance bucket: `strong_gainer`, `gainer`, `loser`, or `strong_loser`
- `is_top_10_market_cap`

## Prerequisites

Install these tools before deploying the full stack:

- Docker
- Kubernetes cluster, for example kind, k3d, Docker Desktop Kubernetes, or another local cluster
- `kubectl`
- Helm
- `curl` or `wget`
- `zip` and `unzip`
- Python 3.10+
- Poetry, for local Python development and tests

The deployment script starts and uses a local Docker registry on `localhost:5000`.

## Environment Configuration

Create a `.env` file in the repository root before running `k8s_init.sh`. The script converts this file into a Kubernetes Secret.

Use the example file as a starting point:

```bash
cp .env.example .env
```

The `.env.example` file includes comments explaining each variable. For real environments, replace all example passwords and secret keys with strong values.

## Deploy To Kubernetes

Deploy the development environment:

```bash
./k8s_init.sh dev
```

Available environments:

```bash
./k8s_init.sh dev
./k8s_init.sh staging
./k8s_init.sh prod
```

Useful options:

```bash
./k8s_init.sh dev --dry-run
./k8s_init.sh dev --skip-docker
./k8s_init.sh dev --skip-helm-deps
./k8s_init.sh dev --skip-local-upload
./k8s_init.sh dev --skip-airflow-dag-run
./k8s_init.sh dev --skip-superset-import
```

By default, `k8s_init.sh`:

1. Downloads required Spark and Iceberg build artifacts into `docker/cache/`.
2. Builds and pushes local Spark, Spark Jupyter, Airflow, and Polaris init images.
3. Updates Helm dependencies.
4. Creates the Kubernetes namespace and Secret.
5. Uploads `dags/`, `src/`, and `dbt_project/` into Airflow through a ConfigMap.
6. Deploys the lakehouse Helm chart.
7. Runs the Polaris init job to create the `coins` catalog and MinIO bucket.
8. Triggers the `coins_pipeline` Airflow DAG.
9. Imports Superset datasource and dashboard exports if the files exist in `exports/`.

## Access Services

After deployment, inspect pods:

```bash
kubectl get pods -n lakehouse-dev
```

Port-forward services:

```bash
kubectl port-forward -n lakehouse-dev svc/lakehouse-dev-minio 9000:9000
kubectl port-forward -n lakehouse-dev svc/lakehouse-dev-polaris 8181:8181
kubectl port-forward -n lakehouse-dev svc/lakehouse-dev-spark-jupyter 8888:8888
kubectl port-forward -n lakehouse-dev svc/lakehouse-dev-airflow 8080:8080
kubectl port-forward -n lakehouse-dev svc/lakehouse-dev-trino 8081:8080
kubectl port-forward -n lakehouse-dev svc/lakehouse-dev-superset 8088:8088
```

Then open:

- Airflow: `http://localhost:8080`
- Superset: `http://localhost:8088`
- MinIO API: `http://localhost:9000`
- Polaris: `http://localhost:8181`
- Spark Jupyter: `http://localhost:8888`
- Trino: `http://localhost:8081`

## Airflow Workflows

### Daily Pipeline

The `coins_pipeline` DAG runs daily and has two tasks:

1. `ingest_bronze_coins` runs `spark-submit` for the Python ingestion pipeline.
2. `build_coins_models` runs `dbt build --select silver_coins+`.

Trigger it manually:

```bash
kubectl exec -n lakehouse-dev deployment/lakehouse-dev-airflow-scheduler \
  -- airflow dags trigger coins_pipeline
```

### Backfill

The `coins_silver_backfill` DAG rebuilds Silver and downstream Gold models for a date range.

Example:

```bash
kubectl exec -n lakehouse-dev deployment/lakehouse-dev-airflow-scheduler \
  -- airflow dags trigger coins_silver_backfill \
  --conf '{"backfill_start_date":"2024-01-01","backfill_end_date":"2024-01-31"}'
```

There is also a helper script in `backfill_scripts/backfill_silver_coins.sh`.

```bash
./backfill_scripts/backfill_silver_coins.sh dev 2024-01-01 2024-01-31
```

## Run dbt Manually

When Trino is reachable, dbt can be run from the `dbt_project` directory:

```bash
cd dbt_project
dbt build --profiles-dir .
```

Common environment overrides:

```bash
export DBT_TRINO_HOST=localhost
export DBT_TRINO_PORT=8081
export DBT_TRINO_CATALOG=iceberg
export DBT_TRINO_SCHEMA=coins
dbt build --profiles-dir .
```

Run only Silver and downstream models:

```bash
dbt build --profiles-dir . --select silver_coins+
```

Run a backfill:

```bash
dbt build --profiles-dir . --select silver_coins+ \
  --vars '{"backfill_start_date":"2024-01-01","backfill_end_date":"2024-01-31"}'
```

## Local Development

Install dependencies:

```bash
poetry install
```

Run tests:

```bash
poetry run pytest
```

Run linting:

```bash
poetry run ruff check .
```

Run formatting:

```bash
poetry run ruff format .
```

The integration test for Iceberg uses Spark and may download Spark/Iceberg dependencies if they are not already cached locally.

## Project Structure

```text
.
|-- src/crypto_data_pipeline/      # Python ingestion pipeline
|-- dbt_project/                   # dbt models and Trino profile
|-- dags/                          # Airflow DAGs
|-- charts/                        # Helm charts
|-- environments/                  # dev/staging/prod Helm values
|-- docker/                        # Dockerfiles for Spark, Airflow, Polaris init
|-- scripts/polaris/               # Polaris catalog initialization
|-- exports/                       # Superset datasource/dashboard exports
|-- tests/                         # Unit and integration tests
|-- k8s_init.sh                    # Main deployment script
`-- pyproject.toml                 # Python dependencies and tooling
```

## Troubleshooting

Check pod status:

```bash
kubectl get pods -n lakehouse-dev
```

Check Airflow scheduler logs:

```bash
kubectl logs -n lakehouse-dev deployment/lakehouse-dev-airflow-scheduler
```

Check Trino logs:

```bash
kubectl logs -n lakehouse-dev deployment/lakehouse-dev-trino
```

Check a failed Helm deployment:

```bash
helm status lakehouse-dev -n lakehouse-dev
kubectl describe pod -n lakehouse-dev <pod-name>
```

Common issues:

- Missing `.env`: create the root `.env` file before running `k8s_init.sh`.
- Image pull errors: make sure the local registry is running on `localhost:5000` and images were pushed.
- dbt cannot connect to Trino: verify the Trino pod is ready and the `DBT_TRINO_*` environment variables point to the correct host and port.
- Spark cannot write Iceberg tables: verify Polaris, MinIO, and the `polaris-init-service-credentials` Secret are created.
