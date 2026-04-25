from pyspark.sql import SparkSession

from crypto_data_pipeline.extract.ingest_coins import fetch_coins
from crypto_data_pipeline.load.load_coins import load_coins_to_iceberg
from crypto_data_pipeline.transform.transform_coins import parse_coins

TABLE = "polaris.coins.market"


def main() -> None:
    spark = (
        SparkSession.builder.appName("Crypto Data Pipeline")
        .config(
            "spark.sql.extensions",
            "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions",
        )
        .config("spark.sql.catalog.polaris", "org.apache.iceberg.spark.SparkCatalog")
        .config("spark.sql.catalog.polaris.type", "rest")
        .config("spark.sql.catalog.polaris.uri", "http://polaris:8181/api/catalog")
        .config("spark.sql.catalog.polaris.credential", "root:s3cr3t")
        .config("spark.sql.catalog.polaris.warehouse", "coins")
        .config("spark.sql.catalog.polaris.scope", "PRINCIPAL_ROLE:ALL")
        .config("spark.sql.catalog.polaris.io-impl", "org.apache.iceberg.aws.s3.S3FileIO")
        .config("spark.sql.catalog.polaris.s3.endpoint", "http://minio:9000")
        .config("spark.sql.catalog.polaris.s3.path-style-access", "true")
        .getOrCreate()
    )

    raw = fetch_coins()
    coins, errors = parse_coins(raw)

    if errors:
        print(f"Skipped {len(errors)} invalid records")

    rows = [c.model_dump(by_alias=False) for c in coins]
    df = spark.createDataFrame(rows)
    load_coins_to_iceberg(df, spark, TABLE)


if __name__ == "__main__":
    main()
