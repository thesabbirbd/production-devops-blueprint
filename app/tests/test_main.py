"""Unit tests for the DevOps Engineer Assessment FastAPI service."""

from __future__ import annotations

import json
import logging

from fastapi.testclient import TestClient

from app.main import APP_VERSION, JsonFormatter, app, app_state


client = TestClient(app)


def test_root_endpoint():
    response = client.get("/")
    assert response.status_code == 200
    body = response.json()
    assert body["message"] == "Hello from DevOps Task!"
    assert body["status"] == "running"
    assert body["version"] == APP_VERSION
    assert "X-Request-ID" in response.headers


def test_health_endpoint_healthy():
    app_state.ready = True
    app_state.shutting_down = False
    response = client.get("/health")
    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "healthy"
    assert body["version"] == APP_VERSION
    assert "uptime_seconds" in body


def test_health_endpoint_shutting_down():
    app_state.ready = False
    app_state.shutting_down = True
    try:
        response = client.get("/health")
        assert response.status_code == 503
        assert response.json()["status"] == "shutting_down"
    finally:
        app_state.ready = True
        app_state.shutting_down = False


def test_metrics_endpoint_exposes_prometheus_series():
    # Generate at least one request and one 404 error first
    client.get("/")
    client.get("/nonexistent-path")

    response = client.get("/metrics")
    assert response.status_code == 200
    text = response.text
    assert "http_requests_total" in text
    assert "http_request_errors_total" in text
    assert "http_request_duration_seconds_bucket" in text
    assert 'endpoint="unmatched"' in text


def test_json_log_formatter_structure():
    formatter = JsonFormatter()
    record = logging.LogRecord(
        name="devops_app",
        level=logging.INFO,
        pathname=__file__,
        lineno=1,
        msg="Test log %s",
        args=("ok",),
        exc_info=None,
    )
    record.request_id = "req-123"
    record.path = "/health"
    record.status_code = 200

    formatted = formatter.format(record)
    parsed = json.loads(formatted)
    assert parsed["level"] == "INFO"
    assert parsed["message"] == "Test log ok"
    assert parsed["request_id"] == "req-123"
    assert parsed["path"] == "/health"
    assert parsed["status_code"] == 200
    assert "timestamp" in parsed


def test_debug_error_disabled_by_default():
    response = client.get("/debug/error")
    assert response.status_code == 404
