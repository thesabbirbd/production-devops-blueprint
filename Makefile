.PHONY: help venv test lint docker-build docker-up docker-down health-check shellcheck hadolint helm-lint

PYTHON ?= python3
VENV ?= .venv
APP_VERSION ?= $(shell cat VERSION)

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

venv: ## Create virtualenv and install dev dependencies
	$(PYTHON) -m venv $(VENV)
	$(VENV)/bin/pip install --upgrade pip
	$(VENV)/bin/pip install -r app/requirements-dev.txt

lint: ## Run Ruff linter on Python code
	$(VENV)/bin/ruff check app/

test: ## Run pytest unit tests with coverage
	$(VENV)/bin/pytest

docker-build: ## Build production multi-stage Docker image and print its size
	docker build --build-arg APP_VERSION=$(APP_VERSION) -t devops-assessment-service:$(APP_VERSION) .
	docker images devops-assessment-service:$(APP_VERSION) --format "table {{.Repository}}\t{{.Tag}}\t{{.Size}}"

docker-up: ## Start the application locally via docker compose
	docker compose up -d --build
	@echo "Waiting for /health..."
	@sleep 3
	@curl -fsS http://localhost:8080/health && echo ""

docker-down: ## Stop local docker compose stack
	docker compose down

shellcheck: ## Lint Bash scripts with ShellCheck
	shellcheck --severity=warning scripts/*.sh

hadolint: ## Lint Dockerfile with Hadolint (via Docker)
	docker run --rm -i hadolint/hadolint:v2.12.0 < Dockerfile

helm-lint: ## Lint Helm chart with base, staging, and production values
	helm lint helm/devops-app
	helm lint helm/devops-app -f helm/devops-app/values-staging.yaml
	helm lint helm/devops-app -f helm/devops-app/values-production.yaml

health-check: ## Execute system_health.sh in human and JSON modes
	chmod +x scripts/system_health.sh
	./scripts/system_health.sh --help
	./scripts/system_health.sh --disk 80 --cpu 90 --mem 85
	./scripts/system_health.sh --json
