from airflow import DAG
from airflow.operators.bash import BashOperator
from datetime import datetime, timedelta
import os
import shlex

DBT_PROJECT_DIR = os.environ["DBT_PROJECT_DIR"]
DBT_PROFILES_DIR = os.environ["DBT_PROFILES_DIR"]
DBT_BIN = os.environ["DBT_BIN"]
DBT_TARGET_PATH = os.environ["DBT_TARGET_PATH"]
DBT_LOG_PATH = os.environ["DBT_LOG_PATH"]
SPARK_MASTER_URL = os.environ["SPARK_MASTER_URL"]

spark_submit_command = " ".join(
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
        },
    )

    run_pipeline >> build_silver_coins
