from airflow import DAG
from airflow.providers.apache.spark.operators.spark_submit import SparkSubmitOperator
from datetime import datetime, timedelta
import os

MINIO_ENDPOINT = os.getenv("MINIO_ENDPOINT", "http://lakehouse-dev-minio:9000")
POLARIS_URI = os.getenv("POLARIS_URI", "http://lakehouse-dev-polaris:8181")
POLARIS_CLIENT_ID = os.getenv("POLARIS_CLIENT_ID")
POLARIS_CLIENT_SECRET = os.getenv("POLARIS_CLIENT_SECRET")
POLARIS_CREDENTIAL = f"{POLARIS_CLIENT_ID}:{POLARIS_CLIENT_SECRET}"
SPARK_DRIVER_HOST = os.getenv("SPARK_DRIVER_HOST") or os.getenv("POD_IP")
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")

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

    run_pipeline = SparkSubmitOperator(
        task_id="run_coins_pipeline",
        application="/opt/airflow/scripts/crypto_data_pipeline/pipeline.py",
        conn_id="spark-default",
        jars="/opt/spark/jars/iceberg-spark-runtime-3.5_2.12-1.8.0.jar",
        verbose=True,
        py_files="/opt/airflow/scripts",
        conf=spark_conf,
    )
