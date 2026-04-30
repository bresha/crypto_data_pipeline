FROM apache/airflow:2.10.4-python3.10

ARG SPARK_VERSION=3.5.5
ARG HADOOP_PROFILE=hadoop3
ARG ICEBERG_VERSION=1.8.0
ARG AWS_SDK_BUNDLE_VERSION=2.25.0

USER root

# Install Java 17 and Spark client tooling required by spark-submit.
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        ca-certificates \
        openjdk-17-jdk \
        procps && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

COPY docker/cache/spark/spark-${SPARK_VERSION}-bin-${HADOOP_PROFILE}.tgz /tmp/spark.tgz

RUN tar -xzf /tmp/spark.tgz -C /opt/ && \
    mv "/opt/spark-${SPARK_VERSION}-bin-${HADOOP_PROFILE}" /opt/spark && \
    rm /tmp/spark.tgz

COPY docker/cache/jars/iceberg-spark-runtime-3.5_2.12-${ICEBERG_VERSION}.jar /opt/spark/jars/
COPY docker/cache/jars/aws-sdk-bundle-${AWS_SDK_BUNDLE_VERSION}.jar /opt/spark/jars/
COPY docker/cache/jars/iceberg-aws-${ICEBERG_VERSION}.jar /opt/spark/jars/

# Environment variables for Spark
ENV SPARK_HOME=/opt/spark
ENV JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
ENV PATH="/home/airflow/.local/bin:${JAVA_HOME}/bin:${SPARK_HOME}/bin:${SPARK_HOME}/sbin:${PATH}"

USER airflow

# Install dbt in the main Airflow environment.
RUN pip install --no-cache-dir \
    "dbt-core==1.9.10" \
    "dbt-trino==1.9.3" \
    requests \
    pydantic
