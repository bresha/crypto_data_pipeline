from datetime import datetime, timedelta
import os
import shlex

from airflow import DAG
from airflow.operators.bash import BashOperator

DBT_PROJECT_DIR = os.environ["DBT_PROJECT_DIR"]
DBT_PROFILES_DIR = os.environ["DBT_PROFILES_DIR"]
DBT_BIN = os.environ["DBT_BIN"]
DBT_TARGET_PATH = os.environ["DBT_TARGET_PATH"]
DBT_LOG_PATH = os.environ["DBT_LOG_PATH"]
SPARK_MASTER_URL = os.environ["SPARK_MASTER_URL"]

COINS_BRONZE_INGEST_COMMAND = " ".join(
    [
        "spark-submit",
        "--master",
        shlex.quote(SPARK_MASTER_URL),
        "--jars",
        shlex.quote("/opt/spark/jars/iceberg-spark-runtime-3.5_2.12-1.8.0.jar"),
        "--py-files",
        shlex.quote("/opt/airflow/scripts"),
        shlex.quote("/opt/airflow/scripts/crypto_data_pipeline/coins_ingest_pipeline.py"),
    ]
)

BUILD_COINS_MODELS_COMMAND = " ".join(
    [
        "set -euxo pipefail;",
        "mkdir -p",
        shlex.quote(DBT_TARGET_PATH),
        shlex.quote(DBT_LOG_PATH) + ";",
        "cd",
        shlex.quote(DBT_PROJECT_DIR) + ";",
        shlex.quote(DBT_BIN),
        "build",
        "--profiles-dir",
        shlex.quote(DBT_PROFILES_DIR),
        "--target-path",
        shlex.quote(DBT_TARGET_PATH),
        "--log-path",
        shlex.quote(DBT_LOG_PATH),
        "--select",
        "silver_coins+",
    ]
)

DBT_ENV = {
    **os.environ,
    "DBT_PROJECT_DIR": DBT_PROJECT_DIR,
    "DBT_PROFILES_DIR": DBT_PROFILES_DIR,
    "DBT_BIN": DBT_BIN,
    "DBT_TARGET_PATH": DBT_TARGET_PATH,
    "DBT_LOG_PATH": DBT_LOG_PATH,
}

default_args = {
    "start_date": datetime(2024, 1, 1),
    "retries": 3,
    "retry_delay": timedelta(minutes=5),
}

with DAG(
    dag_id="coins_pipeline",
    default_args=default_args,
    schedule="@daily",
    catchup=False,
    max_active_runs=1,
) as dag:

    ingest_bronze_coins = BashOperator(
        task_id="ingest_bronze_coins",
        bash_command=COINS_BRONZE_INGEST_COMMAND,
    )

    build_coins_models = BashOperator(
        task_id="build_coins_models",
        bash_command=BUILD_COINS_MODELS_COMMAND,
        env=DBT_ENV,
    )

    ingest_bronze_coins >> build_coins_models
