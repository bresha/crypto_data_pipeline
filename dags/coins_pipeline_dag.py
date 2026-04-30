from airflow import DAG
from airflow.operators.bash import BashOperator
from datetime import datetime, timedelta
import os
import shlex

MINIO_ENDPOINT = os.getenv("MINIO_ENDPOINT", "http://lakehouse-dev-minio:9000")
POLARIS_URI = os.getenv("POLARIS_URI", "http://lakehouse-dev-polaris:8181")
POLARIS_CLIENT_ID = os.getenv("POLARIS_CLIENT_ID")
POLARIS_CLIENT_SECRET = os.getenv("POLARIS_CLIENT_SECRET")
POLARIS_CREDENTIAL = f"{POLARIS_CLIENT_ID}:{POLARIS_CLIENT_SECRET}"
SPARK_DRIVER_HOST = os.getenv("SPARK_DRIVER_HOST") or os.getenv("POD_IP")
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
DBT_PROJECT_DIR = os.getenv("DBT_PROJECT_DIR", "/opt/airflow/dbt")
DBT_PROFILES_DIR = os.getenv("DBT_PROFILES_DIR", DBT_PROJECT_DIR)
DBT_BIN = os.getenv("DBT_BIN", "/home/airflow/.local/bin/dbt")
DBT_TARGET_PATH = os.getenv("DBT_TARGET_PATH", "/tmp/dbt_target")
DBT_LOG_PATH = os.getenv("DBT_LOG_PATH", "/tmp/dbt_logs")

spark_conf = {
    "spark.driver.memory": "2g",
    "spark.executor.memory": "2g",
    "spark.executor.cores": "1",
    "spark.cores.max": "1",
    "spark.eventLog.enabled": "false",
    "spark.driverEnv.AWS_REGION": AWS_REGION,
    "spark.executorEnv.AWS_REGION": AWS_REGION,
    "spark.driverEnv.AWS_DEFAULT_REGION": AWS_REGION,
    "spark.executorEnv.AWS_DEFAULT_REGION": AWS_REGION,

    # Iceberg
    "spark.sql.extensions": "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions",

    # Polaris Catalog
    "spark.sql.catalog.polaris": "org.apache.iceberg.spark.SparkCatalog",
    "spark.sql.catalog.polaris.type": "rest",
    "spark.sql.catalog.polaris.uri": f"{POLARIS_URI}/api/catalog",
    "spark.sql.catalog.polaris.warehouse": "coins",
    "spark.sql.catalog.polaris.oauth2-server-uri": f"{POLARIS_URI}/api/catalog/v1/oauth/tokens",
    "spark.sql.catalog.polaris.scope": "PRINCIPAL_ROLE:ALL",
    "spark.sql.catalog.polaris.header.Polaris-Realm": os.getenv("POLARIS_REALM"),
    "spark.sql.catalog.polaris.client.region": AWS_REGION,
    "spark.sql.catalog.polaris.s3.path-style-access": "true",

    # Polaris auth and MinIO access
    "spark.sql.catalog.polaris.credential": POLARIS_CREDENTIAL,
    "spark.sql.catalog.polaris.s3.endpoint": MINIO_ENDPOINT,
    "spark.sql.catalog.polaris.s3.access-key-id": os.getenv("AWS_ACCESS_KEY_ID"),
    "spark.sql.catalog.polaris.s3.secret-access-key": os.getenv("AWS_SECRET_ACCESS_KEY"),
}

if SPARK_DRIVER_HOST:
    spark_conf["spark.driver.host"] = SPARK_DRIVER_HOST
    spark_conf["spark.driver.bindAddress"] = "0.0.0.0"

spark_submit_command = " ".join(
    [
        "spark-submit",
        "--master",
        shlex.quote(os.getenv("SPARK_MASTER_URL", "spark://lakehouse-dev-spark-master:7077")),
        "--jars",
        shlex.quote("/opt/spark/jars/iceberg-spark-runtime-3.5_2.12-1.8.0.jar"),
        "--py-files",
        shlex.quote("/opt/airflow/scripts"),
        *[
            item
            for key, value in spark_conf.items()
            if value is not None
            for item in ("--conf", shlex.quote(f"{key}={value}"))
        ],
        shlex.quote("/opt/airflow/scripts/crypto_data_pipeline/pipeline.py"),
    ]
)

default_args = {
    "start_date": datetime(2024, 1, 1),
    "retries": 3,
    "retry_delay": timedelta(minutes=5),
}

with DAG(
    dag_id="coins_bronze_pipeline",
    default_args=default_args,
    schedule="@daily",
    catchup=False,
) as dag:

    run_pipeline = BashOperator(
        task_id="run_coins_pipeline",
        bash_command=spark_submit_command,
    )

    build_silver_coins = BashOperator(
        task_id="build_silver_coins",
        bash_command=(
            "set -euxo pipefail; "
            f"mkdir -p {DBT_TARGET_PATH} {DBT_LOG_PATH}; "
            "python -c \""
            "import os, trino; "
            "conn = trino.dbapi.connect("
            "host=os.environ['DBT_TRINO_HOST'], "
            "port=int(os.environ['DBT_TRINO_PORT']), "
            "user=os.environ.get('DBT_TRINO_USER', 'airflow'), "
            "catalog=os.environ['DBT_TRINO_CATALOG'], "
            "schema=os.environ['DBT_TRINO_SCHEMA'], "
            "http_scheme=os.environ.get('DBT_TRINO_HTTP_SCHEME', 'http')); "
            "cur = conn.cursor(); "
            "cur.execute(\\\"CALL iceberg.system.unregister_table(schema_name => 'coins', table_name => 'silver_coins__dbt_backup')\\\"); "
            "print('unregistered stale silver_coins__dbt_backup if present')"
            "\" || true; "
            f"cd {DBT_PROJECT_DIR}; "
            f"{DBT_BIN} build "
            f"--profiles-dir {DBT_PROFILES_DIR} "
            f"--target-path {DBT_TARGET_PATH} "
            f"--log-path {DBT_LOG_PATH} "
            "--select silver_coins"
        ),
        env={
            **os.environ,
            "DBT_PROJECT_DIR": DBT_PROJECT_DIR,
            "DBT_PROFILES_DIR": DBT_PROFILES_DIR,
            "DBT_BIN": DBT_BIN,
            "DBT_TARGET_PATH": DBT_TARGET_PATH,
            "DBT_LOG_PATH": DBT_LOG_PATH,
            "DBT_TRINO_HOST": os.getenv("DBT_TRINO_HOST", "lakehouse-dev-trino"),
            "DBT_TRINO_PORT": os.getenv("DBT_TRINO_PORT", "8080"),
            "DBT_TRINO_CATALOG": os.getenv("DBT_TRINO_CATALOG", "iceberg"),
            "DBT_TRINO_SCHEMA": os.getenv("DBT_TRINO_SCHEMA", "coins"),
        },
    )

    run_pipeline >> build_silver_coins
