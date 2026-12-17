"""Production-grade FastAPI web service for the DevOps Engineer Assessment."""

from __future__ import annotations

import json
import logging
import os
import signal
import sys
import time
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Any

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    Counter,
    Histogram,
    generate_latest,
)

# ---------------------------------------------------------------------------
# Configuration (12-Factor: all config read from environment variables)
# ---------------------------------------------------------------------------
APP_HOST = os.getenv("APP_HOST", "0.0.0.0")
APP_PORT = int(os.getenv("APP_PORT", "8080"))
APP_VERSION = os.getenv("APP_VERSION", "1.0.0")
ENVIRONMENT = os.getenv("ENVIRONMENT", "development")
LOG_LEVEL = os.getenv("LOG_LEVEL", "INFO").upper()
ENABLE_DEBUG_ENDPOINTS = os.getenv("ENABLE_DEBUG_ENDPOINTS", "false").lower() == "true"


# ---------------------------------------------------------------------------
# Structured JSON Logging to stdout
# ---------------------------------------------------------------------------
class JsonFormatter(logging.Formatter):
    """Formats log records as single-line JSON for CloudWatch and Grafana Alloy."""

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "level": record.levelname,
            "logger": record.name,
            "environment": ENVIRONMENT,
            "version": APP_VERSION,
            "message": record.getMessage(),
        }
        # Attach optional HTTP request context fields if provided via `extra`
        for field in ("request_id", "method", "path", "status_code", "duration_ms", "client_ip"):
            value = getattr(record, field, None)
            if value is not None:
                payload[field] = value

        if record.exc_info:
            payload["exception"] = self.formatException(record.exc_info)

        return json.dumps(payload, default=str)


def configure_logging() -> logging.Logger:
    root_logger = logging.getLogger()
    root_logger.handlers.clear()
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())
    root_logger.addHandler(handler)
    root_logger.setLevel(getattr(logging, LOG_LEVEL, logging.INFO))

    # Align uvicorn loggers to JSON stdout as well
    for uvicorn_logger_name in ("uvicorn", "uvicorn.error", "uvicorn.access"):
        uv_logger = logging.getLogger(uvicorn_logger_name)
        uv_logger.handlers.clear()
        uv_logger.propagate = True

    return logging.getLogger("devops_app")


logger = configure_logging()


# ---------------------------------------------------------------------------
# Prometheus Metrics (Low-cardinality labels)
# ---------------------------------------------------------------------------
HTTP_REQUESTS_TOTAL = Counter(
    "http_requests_total",
    "Total number of HTTP requests processed",
    labelnames=("method", "endpoint", "status_code"),
)

HTTP_REQUEST_ERRORS_TOTAL = Counter(
    "http_request_errors_total",
    "Total number of HTTP error responses (status >= 400)",
    labelnames=("method", "endpoint", "status_code"),
)

HTTP_REQUEST_DURATION_SECONDS = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency in seconds",
    labelnames=("method", "endpoint"),
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0),
)


# ---------------------------------------------------------------------------
# Application State & Graceful SIGTERM Shutdown
# ---------------------------------------------------------------------------
class AppState:
    def __init__(self) -> None:
        self.ready: bool = True
        self.shutting_down: bool = False
        self.started_at: float = time.time()


app_state = AppState()


def _handle_sigterm(signum: int, _frame: Any) -> None:
    """Mark service unready immediately so load balancers stop routing traffic."""
    app_state.ready = False
    app_state.shutting_down = True
    logger.info("Received signal %s; marking service unready for graceful shutdown", signum)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    app_state.ready = True
    app_state.shutting_down = False
    app_state.started_at = time.time()

    # Register SIGTERM handler when running in the main thread
    try:
        signal.signal(signal.SIGTERM, _handle_sigterm)
    except ValueError:
        # Ignored if executed outside main thread (e.g., certain test runners)
        pass

    logger.info(
        "Application started on %s:%s (env=%s, version=%s)",
        APP_HOST,
        APP_PORT,
        ENVIRONMENT,
        APP_VERSION,
    )
    yield
    app_state.ready = False
    app_state.shutting_down = True
    logger.info("Application shutdown complete")


app = FastAPI(
    title="DevOps Engineer Assessment Service",
    version=APP_VERSION,
    lifespan=lifespan,
)


def _normalize_endpoint(request: Request) -> str:
    """Prevent metric cardinality explosion by using route templates instead of raw URLs."""
    route = request.scope.get("route")
    if route is not None and hasattr(route, "path"):
        return str(route.path)
    return "unmatched"


# ---------------------------------------------------------------------------
# Middleware: Request Logging & Prometheus Instrumentation
# ---------------------------------------------------------------------------
@app.middleware("http")
async def observability_middleware(request: Request, call_next):
    request_id = request.headers.get("X-Request-ID", str(uuid.uuid4()))
    start_time = time.perf_counter()
    status_code = 500

    try:
        response: Response = await call_next(request)
        status_code = response.status_code
        response.headers["X-Request-ID"] = request_id
        return response
    except Exception:
        status_code = 500
        logger.exception(
            "Unhandled exception during request",
            extra={
                "request_id": request_id,
                "method": request.method,
                "path": request.url.path,
                "status_code": status_code,
                "client_ip": request.client.host if request.client else "unknown",
            },
        )
        raise
    finally:
        duration_sec = time.perf_counter() - start_time
        duration_ms = round(duration_sec * 1000, 2)
        endpoint = _normalize_endpoint(request)

        # Avoid polluting app metrics with Prometheus' own /metrics scrapes if desired,
        # or track all endpoints consistently (tracking all with normalized template is standard).
        HTTP_REQUESTS_TOTAL.labels(
            method=request.method,
            endpoint=endpoint,
            status_code=str(status_code),
        ).inc()

        HTTP_REQUEST_DURATION_SECONDS.labels(
            method=request.method,
            endpoint=endpoint,
        ).observe(duration_sec)

        if status_code >= 400:
            HTTP_REQUEST_ERRORS_TOTAL.labels(
                method=request.method,
                endpoint=endpoint,
                status_code=str(status_code),
            ).inc()

        log_level = logging.ERROR if status_code >= 500 else (
            logging.WARNING if status_code >= 400 else logging.INFO
        )
        logger.log(
            log_level,
            "HTTP %s %s -> %s (%.2fms)",
            request.method,
            request.url.path,
            status_code,
            duration_ms,
            extra={
                "request_id": request_id,
                "method": request.method,
                "path": request.url.path,
                "status_code": status_code,
                "duration_ms": duration_ms,
                "client_ip": request.client.host if request.client else "unknown",
            },
        )


# ---------------------------------------------------------------------------
# Endpoints
# ---------------------------------------------------------------------------
@app.get("/")
async def root() -> dict[str, str]:
    """Primary service endpoint."""
    return {
        "message": "Hello from DevOps Task!",
        "status": "running",
        "version": APP_VERSION,
    }


@app.get("/health")
async def health() -> JSONResponse:
    """Liveness and readiness probe endpoint."""
    uptime_seconds = round(time.time() - app_state.started_at, 2)
    if not app_state.ready or app_state.shutting_down:
        return JSONResponse(
            status_code=503,
            content={
                "status": "shutting_down",
                "environment": ENVIRONMENT,
                "version": APP_VERSION,
                "uptime_seconds": uptime_seconds,
            },
        )
    return JSONResponse(
        status_code=200,
        content={
            "status": "healthy",
            "environment": ENVIRONMENT,
            "version": APP_VERSION,
            "uptime_seconds": uptime_seconds,
        },
    )


@app.get("/metrics")
async def metrics() -> Response:
    """Expose Prometheus-formatted operational metrics."""
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/debug/error")
async def simulate_error() -> dict[str, str]:
    """Optional error-spike endpoint for observability verification (disabled by default)."""
    if not ENABLE_DEBUG_ENDPOINTS:
        raise HTTPException(status_code=404, detail="Not Found")
    logger.error("Simulated internal server error triggered via /debug/error")
    raise HTTPException(status_code=500, detail="Simulated internal server error")


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(
        "app.main:app",
        host=APP_HOST,
        port=APP_PORT,
        log_config=None,  # Keep our structured JSON formatter
        timeout_graceful_shutdown=15,
    )
