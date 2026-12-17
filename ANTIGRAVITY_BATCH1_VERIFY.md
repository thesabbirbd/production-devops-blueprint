# Batch 1 Verification Checklist (Run inside Antigravity / Ubuntu Terminal)

Unzip `batch1_app_container_automation.zip` into your new Git repository root, then run:

```bash
# 1. Initialize Git & first clean branch/commit
git init -b main
cp .env.example .env

# 2. Setup Python env, run Ruff lint + Pytest coverage
make venv
make lint
make test

# 3. Verify Dockerfile with Hadolint + build image + check size
make hadolint
make docker-build
# Check non-root user inside container:
docker run --rm devops-assessment-service:1.0.0 id

# 4. Run via Docker Compose & test all 3 endpoints
make docker-up
curl -s http://localhost:8080/ | jq .
curl -s http://localhost:8080/health | jq .
curl -s http://localhost:8080/metrics | head -n 30
# Verify graceful SIGTERM shutdown in logs:
docker compose stop && docker compose logs --tail=20

# 5. Verify Step 6 Bash script (ShellCheck + healthy/warning/JSON exit codes)
chmod +x scripts/system_health.sh
shellcheck scripts/system_health.sh
./scripts/system_health.sh --help
./scripts/system_health.sh --disk 80 --cpu 90 --mem 85
echo "Exit code: $?"
./scripts/system_health.sh --disk 1 --json || echo "Expected warning/critical exit code: $?"
```

Once all checks pass cleanly, commit Batch 1 (`feat: add FastAPI service, multi-stage Dockerfile, compose, and system health script`) and request **Batch 2 (CI/CD + Terraform + Kubernetes)**!
