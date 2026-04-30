import os

from pyspark.sql import SparkSession


def create_spark_session(app_name: str = "Crypto Data Pipeline") -> SparkSession:
    aws_region = os.getenv("AWS_REGION", "us-east-1")
    minio_endpoint = os.getenv("MINIO_ENDPOINT", "http://lakehouse-dev-minio:9000")
    polaris_uri = os.getenv("POLARIS_URI", "http://lakehouse-dev-polaris:8181")
    polaris_client_id = os.getenv("POLARIS_CLIENT_ID")
    polaris_client_secret = os.getenv("POLARIS_CLIENT_SECRET")
    spark_driver_host = os.getenv("SPARK_DRIVER_HOST") or os.getenv("POD_IP")

    spark_conf = {
        "spark.driver.memory": "2g",
        "spark.executor.memory": "2g",
        "spark.executor.cores": "1",
        "spark.cores.max": "1",
        "spark.eventLog.enabled": "false",
        "spark.driverEnv.AWS_REGION": aws_region,
        "spark.executorEnv.AWS_REGION": aws_region,
        "spark.driverEnv.AWS_DEFAULT_REGION": aws_region,
        "spark.executorEnv.AWS_DEFAULT_REGION": aws_region,
        "spark.sql.extensions": "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions",
        "spark.sql.catalog.polaris": "org.apache.iceberg.spark.SparkCatalog",
        "spark.sql.catalog.polaris.type": "rest",
        "spark.sql.catalog.polaris.uri": f"{polaris_uri}/api/catalog",
        "spark.sql.catalog.polaris.warehouse": "coins",
        "spark.sql.catalog.polaris.oauth2-server-uri": f"{polaris_uri}/api/catalog/v1/oauth/tokens",
        "spark.sql.catalog.polaris.scope": "PRINCIPAL_ROLE:ALL",
        "spark.sql.catalog.polaris.header.Polaris-Realm": os.getenv("POLARIS_REALM"),
        "spark.sql.catalog.polaris.client.region": aws_region,
        "spark.sql.catalog.polaris.s3.path-style-access": "true",
        "spark.sql.catalog.polaris.credential": (
            f"{polaris_client_id}:{polaris_client_secret}"
            if polaris_client_id and polaris_client_secret
            else None
        ),
        "spark.sql.catalog.polaris.s3.endpoint": minio_endpoint,
        "spark.sql.catalog.polaris.s3.access-key-id": os.getenv("AWS_ACCESS_KEY_ID"),
        "spark.sql.catalog.polaris.s3.secret-access-key": os.getenv("AWS_SECRET_ACCESS_KEY"),
    }

    if spark_driver_host:
        spark_conf["spark.driver.host"] = spark_driver_host
        spark_conf["spark.driver.bindAddress"] = "0.0.0.0"

    builder = SparkSession.builder.appName(app_name)
    for key, value in spark_conf.items():
        if value is not None:
            builder = builder.config(key, value)

    return builder.getOrCreate()
