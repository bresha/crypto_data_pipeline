from datetime import datetime, timedelta
import os

from airflow import DAG
from airflow.operators.bash import BashOperator

DBT_PROJECT_DIR = os.environ["DBT_PROJECT_DIR"]
DBT_PROFILES_DIR = os.environ["DBT_PROFILES_DIR"]
DBT_BIN = os.environ["DBT_BIN"]
DBT_TARGET_PATH = os.environ["DBT_TARGET_PATH"]
DBT_LOG_PATH = os.environ["DBT_LOG_PATH"]

default_args = {
    "start_date": datetime(2024, 1, 1),
    "retries": 1,
    "retry_delay": timedelta(minutes=5),
}

with DAG(
    dag_id="coins_silver_backfill",
    default_args=default_args,
    schedule=None,
    catchup=False,
    params={
        "backfill_start_date": "",
        "backfill_end_date": "",
    },
) as dag:

    backfill_silver_coins = BashOperator(
        task_id="backfill_silver_coins",
        bash_command=(
            "set -euxo pipefail; "
            "BACKFILL_START_DATE=\"{{ dag_run.conf.get('backfill_start_date', params.backfill_start_date) }}\"; "
            "BACKFILL_END_DATE=\"{{ dag_run.conf.get('backfill_end_date', params.backfill_end_date) }}\"; "
            "test -n \"$BACKFILL_START_DATE\"; "
            "test -n \"$BACKFILL_END_DATE\"; "
            f"mkdir -p {DBT_TARGET_PATH} {DBT_LOG_PATH}; "
            f"cd {DBT_PROJECT_DIR}; "
            f"{DBT_BIN} build "
            f"--profiles-dir {DBT_PROFILES_DIR} "
            f"--target-path {DBT_TARGET_PATH} "
            f"--log-path {DBT_LOG_PATH} "
            "--select silver_coins+ "
            '--vars "{'
            '\\"backfill_start_date\\": \\"$BACKFILL_START_DATE\\", '
            '\\"backfill_end_date\\": \\"$BACKFILL_END_DATE\\"'
            '}"'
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
