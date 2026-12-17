# syntax=docker/dockerfile:1.7

# ==============================================================================
# Stage 1: Builder — install dependencies into an isolated virtual environment
# ==============================================================================
FROM python:3.12.8-alpine3.21 AS builder

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /build

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY app/requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

# ==============================================================================
# Stage 2: Runtime — minimal Alpine image, non-root user, OCI labels, HEALTHCHECK
# ==============================================================================
FROM python:3.12.8-alpine3.21 AS runtime

ARG APP_VERSION=1.0.0
ARG GIT_SHA=dev
ARG BUILD_DATE=unknown

LABEL org.opencontainers.image.title="devops-assessment-service" \
      org.opencontainers.image.description="Production-hardened FastAPI service with Prometheus metrics and JSON logging" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.licenses="MIT"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" \
    APP_HOST="0.0.0.0" \
    APP_PORT="8080" \
    APP_VERSION="${APP_VERSION}" \
    ENVIRONMENT="production" \
    LOG_LEVEL="INFO"

WORKDIR /app

# Create dedicated non-root user & group (UID/GID 10001)
RUN apk upgrade --no-cache && \
    addgroup -g 10001 -S appgroup && \
    adduser -u 10001 -S appuser -G appgroup -h /app -s /sbin/nologin

# Copy virtualenv and application code with strict ownership
COPY --from=builder --chown=10001:10001 /opt/venv /opt/venv
COPY --chown=10001:10001 app/ ./app/

USER 10001:10001

EXPOSE 8080

# Built-in Python healthcheck avoids installing curl/wget in the runtime image
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD python -c "import os, sys, urllib.request; port = os.getenv('APP_PORT', '8080'); resp = urllib.request.urlopen(f'http://127.0.0.1:{port}/health', timeout=3); sys.exit(0 if resp.status == 200 else 1)"

STOPSIGNAL SIGTERM

CMD ["sh", "-c", "exec uvicorn app.main:app --host ${APP_HOST} --port ${APP_PORT} --no-access-log --timeout-graceful-shutdown 15"]
