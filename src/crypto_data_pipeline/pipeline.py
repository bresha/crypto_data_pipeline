import sys
sys.path.insert(0, "/opt/airflow/scripts")

import os

from pyspark.sql import SparkSession

from crypto_data_pipeline.extract.ingest_coins import fetch_coins
from crypto_data_pipeline.load.load_coins import load_coins_to_iceberg
from crypto_data_pipeline.transform.transform_coins import parse_coins

TABLE = "polaris.coins.bronze_coins"


def run_pipeline() -> None:
    spark = (
        SparkSession.builder.appName("Crypto Data Pipeline")
        .getOrCreate()
    )

    spark.sql("CREATE NAMESPACE IF NOT EXISTS polaris.coins")
    
    spark.sql(f"""
        CREATE TABLE IF NOT EXISTS {TABLE} (
            id STRING,
            symbol STRING,
            name STRING,
            price_usd DOUBLE,
            market_cap DOUBLE,
            volume_24h DOUBLE,
            price_change_24h DOUBLE,
            price_change_percentage_24h DOUBLE,
            last_updated TIMESTAMP
        ) USING iceberg
    """)

    raw = fetch_coins()
    coins, errors = parse_coins(raw)

    if errors:
        print(f"Skipped {len(errors)} invalid records")

    rows = [c.model_dump(by_alias=False) for c in coins]
    df = spark.createDataFrame(rows)
    load_coins_to_iceberg(df, spark, TABLE)


if __name__ == "__main__":
    run_pipeline()
