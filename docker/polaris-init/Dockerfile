FROM alpine:3.20

ENV KUBECTL_VERSION=v1.31.0

RUN apk add --no-cache \
    curl \
    jq \
    bash \
    ca-certificates \
    wget \
    && update-ca-certificates

ADD https://dl.min.io/client/mc/release/linux-amd64/archive/mc.RELEASE.2024-11-21T17-21-54Z \
    /usr/local/bin/mc

RUN chmod +x /usr/local/bin/mc

RUN wget https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl \
    -O /usr/local/bin/kubectl \
    && chmod +x /usr/local/bin/kubectl

COPY scripts/polaris/init_polaris.sh /init_polaris.sh
RUN chmod +x /init_polaris.sh

CMD ["/init_polaris.sh"]