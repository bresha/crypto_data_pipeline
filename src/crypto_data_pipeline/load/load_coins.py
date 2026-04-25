from pyspark.sql import DataFrame, SparkSession


def load_coins_to_iceberg(df: DataFrame, spark: SparkSession, table_name: str) -> None:
    """
    Load the coins DataFrame into an Iceberg table.

    Args:
        df (DataFrame): The DataFrame containing coin data.
        spark (SparkSession): The SparkSession to use for writing to Iceberg.
        table_name (str): The name of the Iceberg table to write to.
    """
    df.writeTo(table_name).append()
