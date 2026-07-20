FROM ubuntu:22.04

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        logrotate \
        cron \
        bash \
        coreutils \
        gzip \
        util-linux \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/linux-log-rotation

COPY app/ ./app/
COPY scripts/ ./scripts/
COPY logrotate/ ./logrotate/
COPY docker/demo-myapp.logrotate.conf ./docker/demo-myapp.logrotate.conf
COPY docker/entrypoint.sh ./docker/entrypoint.sh

RUN chmod +x app/generate_logs.sh scripts/rotate_logs.sh docker/entrypoint.sh && \
    mkdir -p /var/log/myapp

ENTRYPOINT ["./docker/entrypoint.sh"]
