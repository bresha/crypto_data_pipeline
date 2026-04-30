FROM apache/spark:3.5.5-scala2.12-java17-python3-ubuntu

ARG ICEBERG_VERSION=1.8.0
ARG AWS_SDK_BUNDLE_VERSION=2.25.0

USER root

RUN apt-get update && apt-get install -y --no-install-recommends \
    procps \
    python3-pip \
    zip \
    unzip \
    && rm -rf /var/lib/apt/lists/*

RUN pip install --no-cache-dir \
    jupyter \
    jupyterlab \
    requests \
    pydantic \
    pyspark==3.5.5

COPY docker/cache/jars/iceberg-spark-runtime-3.5_2.12-${ICEBERG_VERSION}.jar /opt/spark/jars/
COPY docker/cache/jars/aws-sdk-bundle-${AWS_SDK_BUNDLE_VERSION}.jar /opt/spark/jars/
COPY docker/cache/jars/iceberg-aws-${ICEBERG_VERSION}.jar /opt/spark/jars/

COPY spark-defaults.conf /opt/spark/conf/spark-defaults.conf

ENV SPARK_HOME=/opt/spark
ENV PYTHONPATH=/opt/spark/app/src:/home/jovyan/work
ENV PYSPARK_PYTHON=python3
ENV PYSPARK_DRIVER_PYTHON=python3
ENV SPARK_MASTER_URL=spark://spark-master:7077


RUN mkdir -p /opt/spark/notebooks

WORKDIR /opt/spark/notebooks

EXPOSE 8888

CMD ["jupyter", "notebook", \
     "--ip=0.0.0.0", \
     "--port=8888", \
     "--no-browser", \
     "--allow-root", \
     "--NotebookApp.token=''", \
     "--NotebookApp.password=''", \
     "--NotebookApp.allow_remote_access=True"]
