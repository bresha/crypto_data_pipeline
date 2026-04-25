import pytest
from pyspark.sql import SparkSession

from crypto_data_pipeline.load.load_coins import load_coins_to_iceberg


@pytest.fixture(scope="session")
def spark_session(tmp_path_factory) -> SparkSession:
    warehouse = str(tmp_path_factory.mktemp("warehouse"))
    spark = (
        SparkSession.builder.appName("Test Load Coins")
        .master("local[*]")
        .config("spark.jars.packages", "org.apache.iceberg:iceberg-spark-runtime-3.5_2.12:1.9.1")
        .config(
            "spark.sql.extensions",
            "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions",
        )
        .config("spark.sql.catalog.local", "org.apache.iceberg.spark.SparkCatalog")
        .config("spark.sql.catalog.local.type", "hadoop")
        .config("spark.sql.catalog.local.warehouse", warehouse)
        .getOrCreate()
    )

    return spark


def test_load_coins_to_iceberg_writes_data(spark_session, sample_api_response):

    spark_session.sql("CREATE NAMESPACE IF NOT EXISTS local.test_db")
    spark_session.sql("""
        CREATE TABLE IF NOT EXISTS local.test_db.coins (
            id STRING,
            symbol STRING,
            name STRING,
            current_price DOUBLE,
            market_cap BIGINT,
            total_volume BIGINT,
            price_change_24h DOUBLE,
            price_change_percentage_24h DOUBLE,
            last_updated TIMESTAMP
        ) USING iceberg
    """)

    df = spark_session.createDataFrame(sample_api_response)
    df = df.withColumn("last_updated", df["last_updated"].cast("timestamp"))
    load_coins_to_iceberg(df, spark_session, "local.test_db.coins")

    df = spark_session.sql("SELECT * FROM local.test_db.coins")
    result = df.collect()

    assert len(result) == 2
    assert result[0]["id"] == "bitcoin"
    assert result[1]["id"] == "ethereum"
