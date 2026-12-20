# Production DevOps Blueprint — End-to-End Cloud-Native Platform

[![PR Checks](https://github.com/thesabbirbd/production-devops-blueprint/actions/workflows/pr-checks.yml/badge.svg)](https://github.com/thesabbirbd/production-devops-blueprint/actions/workflows/pr-checks.yml)
[![Deploy](https://github.com/thesabbirbd/production-devops-blueprint/actions/workflows/deploy.yml/badge.svg)](https://github.com/thesabbirbd/production-devops-blueprint/actions/workflows/deploy.yml)
[![Python 3.12](https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white)](https://www.python.org/)
[![FastAPI](https://img.shields.io/badge/FastAPI-0.115.6-009688?logo=fastapi&logoColor=white)](https://fastapi.tiangolo.com/)
[![Docker](https://img.shields.io/badge/Docker-Multi--Stage%20132MB-2496ED?logo=docker&logoColor=white)](https://www.docker.com/)
[![Terraform](https://img.shields.io/badge/Terraform-AWS%20IaC-7B42BC?logo=terraform&logoColor=white)](https://www.terraform.io/)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-kind%20%2B%20HPA-326CE5?logo=kubernetes&logoColor=white)](https://kubernetes.io/)
[![Helm](https://img.shields.io/badge/Helm-v3%20Chart-0F1689?logo=helm&logoColor=white)](helm/devops-app/Chart.yaml)
[![Ansible](https://img.shields.io/badge/Ansible-Server%20Hardening-EE0000?logo=ansible&logoColor=white)](ansible/playbook.yml)
[![Cosign](https://img.shields.io/badge/Supply%20Chain-Cosign%20%2B%20CycloneDX%20SBOM-4C1?logo=sigstore&logoColor=white)](.github/workflows/deploy.yml)
[![Observability](https://img.shields.io/badge/Observability-Prometheus%20%2B%20Alertmanager%20%2B%20Grafana%20%2B%20Loki-F46800?logo=grafana&logoColor=white)](https://grafana.com/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Production-grade web service built with **FastAPI**, hardened in a **multi-stage Alpine Docker container**, validated and deployed via **GitHub Actions (OIDC + SSM + automatic rollback)** onto **AWS EC2 provisioned with Terraform**, orchestrated on **Kubernetes (`kind`)**, monitored via a full **Observability-as-Code stack (Prometheus, Grafana, Loki, Grafana Alloy, Node Exporter, cAdvisor)**, and automated with **POSIX/Bash health tooling**.

---

## Table of Contents

1. [Repository Structure](#1-repository-structure)
2. [Prerequisites & Local Quickstart (`docker compose`)](#2-prerequisites--local-quickstart-docker-compose)
3. [Running Tests, Health Automation, Terraform & Kubernetes](#3-running-tests-health-automation-terraform--kubernetes)
4. [System Architecture Diagrams](#4-system-architecture-diagrams)
5. [Design Decisions & Engineering Trade-offs](#5-design-decisions--engineering-trade-offs)
6. [Deployment & Rollback Strategy](#6-deployment--rollback-strategy)
7. [Security Considerations](#7-security-considerations)
8. [Observability Dashboards, Alerting & Error Spike Walkthrough](#8-observability-dashboards-alerting--error-spike-walkthrough)
9. [Monthly AWS Production Cost Estimate](#9-monthly-aws-production-cost-estimate)
10. [What I Would Improve With More Time](#10-what-i-would-improve-with-more-time)
11. [AI Tooling Usage Note](#11-ai-tooling-usage-note)
12. [Required GitHub Secrets & Variables](#12-required-github-secrets--variables-githubworkflowsdeployyml)
13. [Verified Terraform Evidence](#13-verified-terraform-evidence)
14. [Bonus Features Implemented & Verification](#14-bonus-features-implemented--verification)

---

## 1. Repository Structure

```text
.
├── app/
│   ├── main.py                         # FastAPI service (/, /health, /metrics, JSON stdout logs, SIGTERM graceful shutdown)
│   ├── requirements.txt                # Pinned runtime dependencies
│   ├── requirements-dev.txt            # Pinned lint/test dependencies (ruff, pytest, pytest-cov, httpx)
│   └── tests/test_main.py              # Unit tests for endpoints, Prometheus series, JSON logs & shutdown state
├── Dockerfile                          # Multi-stage python:3.12.8-alpine3.21 build, UID 10001, OCI labels, HEALTHCHECK
├── .dockerignore                       # Excludes tests, IaC, K8s, git history, and local secrets from build context
├── docker-compose.yml                  # Local app stack on port 8080 (read-only rootfs, cap_drop ALL, resource limits)
├── docker-compose.monitoring.yml       # Full 6-component observability stack (only Grafana :3000 exposed to host)
├── .github/workflows/
│   ├── pr-checks.yml                   # PR gates: Ruff, pytest+coverage, Hadolint, ShellCheck, Helm Lint, Trivy (CRITICAL fails)
│   └── deploy.yml                      # Main pipeline: multi-arch amd64/arm64, SHA+SemVer tags, GHCR, SBOM+Cosign, OIDC->SSM EC2 deploy
├── terraform/
│   ├── backend.tf                      # Terraform >=1.10, AWS provider ~>5.80, S3 remote state + native lockfile
│   ├── variables.tf / outputs.tf       # Parameterized staging/production inputs and deployment outputs
│   ├── main.tf                         # Default VPC, least-privilege SG (no SSH 22), IAM Instance Profile, CloudWatch Logs, EC2
│   ├── user_data.sh.tftpl              # EC2 bootstrap installing Docker + awslogs driver and running the container
│   └── environments/                   # staging.tfvars & production.tfvars
├── k8s/
│   ├── kind-config.yaml                # Local kind cluster with Ingress port mappings
│   ├── configmap.yaml                  # Non-sensitive runtime environment config
│   ├── secret.example.yaml             # Template only (real Secret created imperatively via kubectl)
│   ├── deployment.yaml                 # 2 replicas, RollingUpdate (maxUnavailable: 0), probes, non-root, readOnlyRootFilesystem
│   ├── service.yaml                    # ClusterIP service
│   ├── ingress.yaml                    # Ingress resource
│   └── hpa.yaml                        # CPU-based HorizontalPodAutoscaler (2..5 replicas)
├── helm/
│   └── devops-app/                     # Helm v3 chart (Chart.yaml, values.yaml, values-staging.yaml, values-production.yaml, templates/)
├── ansible/
│   ├── inventory.ini.example           # Sample Ansible inventory for target Linux hosts
│   └── playbook.yml                    # Idempotent SSH/UFW/fail2ban hardening + system_health.sh systemd timer setup
├── observability/
│   ├── prometheus/                     # prometheus.yml (15d retention) + alert-rules.yml (4 alert rules)
│   ├── alertmanager/alertmanager.yml   # Alert routing, grouping, inhibition & Slack/Discord webhook receiver
│   ├── loki/loki-config.yml            # TSDB v13 + 168h (7d) retention + filesystem compactor
│   ├── alloy/config.alloy              # Docker Service Discovery + low-cardinality JSON log pipeline
│   └── grafana/                        # Provisioned datasources, dashboard provider & 3 JSON dashboards
├── docs/screenshots/                   # Verified Grafana observability dashboard screenshots
├── scripts/
│   ├── system_health.sh                # Production Bash health monitor (0/1/2 exit codes, JSON mode, log rotation)
│   ├── systemd/                        # system-health.service + system-health.timer (every 5 minutes)
│   ├── cron/system-health.cron         # Alternative cron schedule (every 5 minutes)
│   └── generate_traffic_and_spike.sh   # Generates baseline traffic + 404/500 error spike for observability verification
└── Makefile                            # Developer shortcuts for venv, lint, test, docker, hadolint, shellcheck
```

---

## 2. Prerequisites & Local Quickstart (`docker compose`)

### Prerequisites
* **Docker Engine 24+** & **Docker Compose v2**
* **Python 3.12+** (for running local unit tests outside Docker)
* **Terraform >= 1.10**, **AWS CLI v2**, **kubectl**, **kind**, and **shellcheck** (for Steps 3, 4, and 6)

### Run the Application + Full Observability Stack Locally

1. **Clone the repository and configure local environment variables:**
   ```bash
   git clone https://github.com/thesabbirbd/production-devops-blueprint.git
   cd production-devops-blueprint
   cp .env.example .env
   ```

2. **Start the application and all observability services (`Prometheus`, `Alertmanager`, `Grafana`, `Loki`, `Grafana Alloy`, `Node Exporter`, `cAdvisor`):**
   ```bash
   ENABLE_DEBUG_ENDPOINTS=true docker compose -f docker-compose.yml -f docker-compose.monitoring.yml up -d --build
   ```

3. **Verify the service endpoints:**
   ```bash
   curl -s http://localhost:8080/
   # {"message":"Hello from DevOps Task!","status":"running","version":"1.0.0"}

   curl -s http://localhost:8080/health
   # {"status":"healthy","environment":"local","version":"1.0.0","uptime_seconds":12.4}

   curl -s http://localhost:8080/metrics | head -n 20
   ```

4. **Access Grafana & Provisioned Dashboards:**
   * Open **http://localhost:3000** in your browser.
   * Sign in with the credentials set in `.env` (`GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD`, default `admin` / `change-me-strong-password`).
   * Navigate to **Dashboards -> DevOps Assessment** to view the three auto-provisioned dashboards:
     1. **Application Overview (Metrics + Loki Logs)**
     2. **Host System Metrics (Node Exporter)**
     3. **Container Resource Metrics (cAdvisor)**

5. **Final Container Image Size:**
   * Built from `python:3.12.8-alpine3.21` (with `apk upgrade --no-cache` security patching) using a two-stage virtual-environment build: **`132 MB`** (content size `32.1 MB`, verified via `docker images devops-assessment-service:1.0.0`).

---

## 3. Running Tests, Health Automation, Terraform & Kubernetes

### A. Unit Tests, Linting & Container Security Scans (Steps 1 & 2)
```bash
make venv
make lint          # Ruff static analysis
make test          # pytest with line coverage report
make hadolint      # Dockerfile best-practice & pinning verification
make shellcheck    # Zero-warning Bash static analysis
```

### B. Linux System Health Automation Script (Step 6)
```bash
chmod +x scripts/system_health.sh
./scripts/system_health.sh --help
./scripts/system_health.sh --disk 80 --cpu 90 --mem 85
./scripts/system_health.sh --json
```
* **Exit Codes:** `0` = healthy, `1` = warning threshold exceeded, `2` = critical threshold exceeded.
* **Systemd Installation (runs every 5 minutes):**
  ```bash
  sudo install -m 0755 scripts/system_health.sh /usr/local/bin/system_health.sh
  sudo cp scripts/systemd/system-health.service /etc/systemd/system/
  sudo cp scripts/systemd/system-health.timer /etc/systemd/system/
  sudo systemctl daemon-reload && sudo systemctl enable --now system-health.timer
  ```

### C. AWS Infrastructure Provisioning with Terraform (Step 3)
1. **Validate formatting and HCL configuration:**
   ```bash
   cd terraform
   terraform fmt -check -recursive
   terraform init -backend=false
   terraform validate
   ```
2. **Initialize with your S3 remote state bucket and apply the target environment (`staging` or `production`):**
   ```bash
   terraform init \
     -backend-config="bucket=<your-unique-tfstate-bucket>" \
     -backend-config="key=devops-assessment/production/terraform.tfstate" \
     -backend-config="region=us-east-1"

   terraform plan -var-file=environments/production.tfvars
   terraform apply -var-file=environments/production.tfvars
   ```
3. **Clean up AWS resources after verification:**
   ```bash
   terraform destroy -var-file=environments/production.tfvars
   ```
   *(If an AWS account is unavailable, you can test `plan`/`apply`/`destroy` locally against a temporary LocalStack container using a local-only `override.tf` — see Section 13.)*

### D. Local Kubernetes Deployment & Zero-Downtime Rollout (Step 4)
1. **Create a `kind` cluster, load local images, and verify pods:**
   ```bash
   kind create cluster --config k8s/kind-config.yaml --name devops-task
   docker build --build-arg APP_VERSION=1.1.0 -t devops-assessment-service:1.1.0 .
   kind load docker-image devops-assessment-service:1.0.0 --name devops-task
   kind load docker-image devops-assessment-service:1.1.0 --name devops-task
   ```
2. **Create the runtime Secret imperatively and apply manifests:**
   ```bash
   kubectl create secret generic devops-app-secret --from-literal=API_KEY=demo-k8s-secret-key
   kubectl apply -f k8s/configmap.yaml -f k8s/deployment.yaml -f k8s/service.yaml -f k8s/ingress.yaml -f k8s/hpa.yaml
   kubectl rollout status deployment/devops-app --timeout=90s
   kubectl get pods,svc,ingress,hpa
   ```
3. **Execute zero-downtime rolling update and `kubectl rollout undo`:**
   ```bash
   kubectl set image deployment/devops-app app=devops-assessment-service:1.1.0
   kubectl rollout status deployment/devops-app --timeout=90s
   kubectl rollout history deployment/devops-app
   kubectl rollout undo deployment/devops-app
   kubectl rollout status deployment/devops-app --timeout=90s
   ```

#### Recorded Rollout & `kubectl rollout undo` Command Output
```text
$ kubectl get pods,svc,ingress,hpa
NAME                             READY   STATUS    RESTARTS   AGE
pod/devops-app-9f45bd78d-c8k7p   1/1     Running   0          13s
pod/devops-app-9f45bd78d-vrkzq   1/1     Running   0          13s

NAME                     TYPE        CLUSTER-IP    EXTERNAL-IP   PORT(S)   AGE
service/devops-app-svc   ClusterIP   10.96.76.94   <none>        80/TCP    13s

NAME                                           HOSTS              PORTS   AGE
ingress.networking.k8s.io/devops-app-ingress   devops-app.local   80      13s

NAME                                                 REFERENCE               TARGETS              MINPODS   MAXPODS   REPLICAS
horizontalpodautoscaler.autoscaling/devops-app-hpa   Deployment/devops-app   cpu: <unknown>/70%   2         5         0

$ kubectl set image deployment/devops-app app=devops-assessment-service:1.1.0
deployment.apps/devops-app image updated
Waiting for deployment "devops-app" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-app" rollout to finish: 1 old replicas are pending termination...
deployment "devops-app" successfully rolled out

$ kubectl rollout undo deployment/devops-app
deployment.apps/devops-app rolled back
Waiting for deployment "devops-app" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "devops-app" rollout to finish: 1 old replicas are pending termination...
deployment "devops-app" successfully rolled out
```

#### Adapting Kubernetes for Production Amazon EKS
* **Ingress Controller:** Replace local `kind` port-mappings with **AWS Load Balancer Controller** provisioning an internet-facing ALB with ACM TLS certificates and WAF rules.
* **Secrets Management:** Replace imperative `kubectl create secret` with **External Secrets Operator (ESO)** syncing secrets from **AWS Secrets Manager** (or AWS KMS-encrypted etcd).
* **Node Autoscaling:** Pair Pod-level HPA with **Karpenter** (or Cluster Autoscaler) across multiple Availability Zones (`topologySpreadConstraints` + `PodDisruptionBudget`).
* **IAM Permissions:** Use **EKS Pod Identity** or **IRSA (IAM Roles for Service Accounts)** so pods never inherit EC2 node-level IAM permissions.

---

## 4. System Architecture Diagrams

### CI/CD, Cloud Deployment & Kubernetes Flow

```mermaid
flowchart LR
    Dev["Developer Push / PR"] --> PR["PR Workflow: Ruff, Pytest, Hadolint, ShellCheck, Helm Lint, Trivy"]
    PR -->|Merge to main| Main["Main Workflow: Buildx Multi-Arch amd64/arm64 + CycloneDX SBOM + Keyless Cosign"]
    Main -->|Push sha-xxx & v1.0.0| GHCR[("GitHub Container Registry")]
    Main -->|GitHub OIDC AssumeRole| AWSIAM["AWS IAM Role - No Static Keys"]
    AWSIAM -->|AWS SSM SendCommand| EC2["AWS EC2 Instance - AL2023"]
    GHCR -->|docker pull| EC2
    EC2 -->|awslogs driver| CW[("CloudWatch Logs")]

    subgraph K8s["Local Kubernetes Cluster - kind / Helm v3 Chart (staging & prod)"]
        Ing["NGINX Ingress"] --> Svc["ClusterIP Service :80"]
        Svc --> Pod1["Pod v1.0.0 non-root ro-fs"]
        Svc --> Pod2["Pod v1.0.0 non-root ro-fs"]
        HPA["CPU HPA 2..6 pods"] -.-> Pod1
    end
```

### Observability Data Flow (Metrics & Logs as Code)

```mermaid
flowchart TB
    App["FastAPI Container :8080"] -->|/metrics| Prom["Prometheus TSDB 15d"]
    Node["Node Exporter :9100"] -->|Host CPU/Mem/Disk/Net| Prom
    CAdv["cAdvisor :8080"] -->|Container cgroup metrics| Prom

    App -->|JSON stdout| Sock["/var/run/docker.sock"]
    Sock -->|Docker SD| Alloy["Grafana Alloy"]
    Alloy -->|Low-cardinality labels + JSON| Loki[("Loki TSDB 7d")]

    Prom -->|4 Active Alert Rules| AM["Alertmanager :9093"]
    AM -->|Grouped Alerts| Hook["Slack / Discord Webhook"]
    Prom --> Graf["Grafana :3000 - Only Exposed Port"]
    Loki --> Graf
```

---

## 5. Design Decisions & Engineering Trade-offs

| Area | Choice Made | Alternative Considered | Why This Choice Fits Best |
| :--- | :--- | :--- | :--- |
| **Base Image** | `python:3.12.8-alpine3.21` (multi-stage) | `gcr.io/distroless/python3` | Alpine keeps the runtime image compact (`132 MB` with `apk upgrade`) while preserving `/bin/sh` for Kubernetes lifecycle hooks and native Python `HEALTHCHECK` without needing a separate static shell binary. |
| **Compute Target** | Single EC2 (`t3.micro`) + Docker + SSM | Amazon ECS Fargate / EKS | Fits cleanly within AWS Free Tier (`$0` during testing), avoids NAT Gateway/EKS control-plane charges (`$73/mo`), and still demonstrates automated container lifecycle management and zero-SSH SSM operations. |
| **Image Tagging** | Immutable `sha-<7char>` + SemVer `vX.Y.Z` | `:latest` tag | Mutable `:latest` tags break deterministic rollbacks and caching. Pinning deployments to `sha-<commit>` guarantees exact artifact traceability. |
| **Secrets Strategy** | GitHub OIDC + `.env` (gitignored) + runtime K8s Secret | Hardcoded keys / committed `.env` | Eliminates long-lived AWS IAM access keys completely; `.env.example` documents required variables without exposing credentials in Git history. |
| **Loki Label Cardinality** | Index only `container`, `service`, `level`, `environment` | Indexing `request_id` or raw `path` as labels | High-cardinality labels create unbounded Loki index streams and degrade query latency. Keeping `request_id` and `path` in the JSON payload lets LogQL filter them on demand (`\| json \| status_code >= 500`) without index bloat. |

---

## 6. Deployment & Rollback Strategy

1. **Pre-Merge Gate:** Every Pull Request runs Ruff linting, `pytest` with an 80% coverage gate, Hadolint, ShellCheck, and a Trivy scan configured to fail immediately on any `CRITICAL` CVE.
2. **Immutable Build, SBOM & Keyless Signing:** Merging to `main` builds multi-architecture (`linux/amd64` + `linux/arm64`) images via Docker Buildx with GitHub Actions caching, pushes immutable `sha-<short>` and `v<semver>` tags to GHCR, generates a **CycloneDX JSON SBOM** (`anchore/sbom-action`) uploaded as a workflow artifact, and signs the pushed digest keylessly with **Sigstore Cosign** via GitHub OIDC.
3. **Zero-SSH Automated EC2 Deployment & Rollback:**
   * GitHub Actions authenticates to AWS via short-lived **OIDC** tokens (`secrets.AWS_ROLE_TO_ASSUME`) and invokes an inline deployment script over **AWS SSM** (`aws ssm send-command`).
   * The SSM command records the currently running `PREV_IMAGE` URI, pulls `NEW_IMAGE`, starts the hardened container (`--read-only`, `--tmpfs /tmp:size=64m`, `--cap-drop ALL`, `awslogs` to `/devops-assessment/production/app`), and runs a `/health` smoke test.
   * If `/health` fails, the script automatically stops the broken container, restarts `PREV_IMAGE`, and exits non-zero so the CI/CD pipeline alerts the team.
4. **Kubernetes Zero-Downtime Rollout & Rollback:**
   * `Deployment` uses `maxSurge: 1` and `maxUnavailable: 0` paired with a `readinessProbe` on `/health` + FastAPI `SIGTERM` graceful shutdown so in-flight requests finish before pod termination.
   * Rollbacks execute instantaneously via `kubectl rollout undo deployment/devops-app`.

---

## 7. Security Considerations

* **Zero Static Cloud Credentials:** GitHub Actions assumes an AWS IAM role via OIDC (`id-token: write`) restricted to `repo:thesabbirbd/production-devops-blueprint:ref:refs/heads/main`.
* **No Inbound SSH (Port 22 Closed):** The EC2 Security Group allows only HTTP (`80`/`8080`); administrative access and deployments occur strictly through authenticated AWS Systems Manager (SSM) sessions.
* **IMDSv2 & Encrypted Storage:** EC2 enforces IMDSv2 (`http_tokens = "required"`) to mitigate SSRF credential theft, and root EBS volumes are KMS/AES-256 encrypted.
* **Container Defense-in-Depth:** Both Docker Compose and Kubernetes run the application as non-root (`UID 10001`), with `read_only` / `readOnlyRootFilesystem: true`, writable `/tmp` mounted as `tmpfs`/`emptyDir`, `no-new-privileges` / `allowPrivilegeEscalation: false`, and all Linux capabilities dropped (`cap_drop: ALL`).
* **Observability Network Isolation:** Only Grafana (`3000`) is bound to the host interface. Prometheus (`9090`), Alertmanager (`9093`), Loki (`3100`), Alloy (`12345`), Node Exporter (`9100`), and cAdvisor (`8080`) communicate exclusively over the internal bridge network (`devops_internal_net`).
* **Host Mount Justification (Node Exporter & cAdvisor):**
  * `node-exporter` mounts `/proc`, `/sys`, and `/` as **read-only (`:ro`)** to read kernel CPU/memory counters and filesystem capacity without write access.
  * `cadvisor` (`gcr.io/cadvisor/cadvisor:v0.52.1`) runs with `cgroup: host` and mounts `/`, `/sys`, `/run/containerd/containerd.sock`, and `/dev/disk/` (`:ro`) with `/dev/kmsg` to inspect container cgroup memory/CPU limits and OOM events across modern `containerd` (`moby` namespace) Docker runtimes.

---

## 8. Observability Dashboards, Alerting & Error Spike Walkthrough

### Alerting Rules & Threshold Rationale (`observability/prometheus/alert-rules.yml`)

| Alert Name | Condition | `for` Duration | Engineering Reasoning |
| :--- | :--- | :--- | :--- |
| **`AppInstanceDown`** | `up{job="devops-app"} == 0` | `1m` | 4 consecutive failed 15s scrapes confirm a real service crash rather than a transient network blip, waking on-call quickly. |
| **`HighHttpErrorRate`** | Error ratio (`4xx+5xx / total`) > `5%` | `2m` | Filters out isolated user typos (`404`) while catching sustained application regressions or bad deployments within 2 minutes. |
| **`HostDiskUsageHigh`** | Root disk usage > `80%` | `5m` | Provides early warning before logs or Docker layers fill the disk (`100%` causes container and journal crashes); `5m` avoids brief temp-file spikes. |
| **`ContainerMemoryNearLimit`** | Container memory > `85%` of cgroup limit | `2m` | Warns before the Linux kernel OOMKiller terminates the container abruptly. |

### Dashboard Screenshots
*(Generated via `ENABLE_DEBUG_ENDPOINTS=true` + `./scripts/generate_traffic_and_spike.sh`)*

![Application Overview Dashboard](docs/screenshots/app-overview.png)
![Host System Metrics Dashboard](docs/screenshots/host-metrics.jpg)
![Container Resource Metrics Dashboard](docs/screenshots/cadvisor-metrics.png)

### Incident Walkthrough: *"An error spike appears on the Application dashboard. How do you find the cause using these tools?"*

1. **Scope the Blast Radius on the Application Dashboard (Metrics):**
   * Look at the **HTTP Request & Error Rate by Endpoint / Status** panel to identify *when* the spike started, *which endpoint* is failing (e.g., `/debug/error` vs `/`), and *which HTTP status code* increased (`500` internal server error vs `404` client routing error).
   * Check the **Request Latency Percentiles (p50 / p95 / p99)** panel right next to it: a sudden jump in `p99` alongside `500`s points toward upstream timeouts or resource saturation, whereas sub-5ms `500`s indicate an immediate application exception.
2. **Correlate Logs in the Same View (Loki Panel):**
   * Drag-select the exact spike window on the metrics graph; Grafana automatically synchronizes the time range of the **Application Structured JSON Logs** panel below it.
   * Filter the Loki query to errors only:
     ```logql
     {container="devops-app", level="ERROR"} | json | status_code >= 500
     ```
   * Inspect the `message`, `exception`, `path`, and `request_id` fields to pinpoint the exact failing code path and trace a single failing request end-to-end.
3. **Rule Out Infrastructure Contention (Container & Host Dashboards):**
   * Switch to **Container Resource Metrics (cAdvisor)** to verify `devops-app` is not hitting its `256 MiB` memory limit (`ContainerMemoryNearLimit`) or CPU throttling (`0.50` cores).
   * Check **Host System Metrics (Node Exporter)** to confirm host disk space (`< 80%`), memory, and network I/O are healthy.

---

## 9. Monthly AWS Production Cost Estimate (`us-east-1`)

| AWS Resource | Specification | Free Tier (First 12 Months) | Standard On-Demand Monthly Cost |
| :--- | :--- | :--- | :--- |
| **EC2 Compute** | 1x `t3.micro` (2 vCPU, 1 GiB RAM, 730 hrs/mo) | `$0.00` (750 hrs/mo included) | `~$7.59 / mo` (`$0.0104/hr`) |
| **EBS Storage** | 12 GB `gp3` encrypted root volume | `$0.00` (30 GB included) | `~$0.96 / mo` (`$0.08/GB-mo`) |
| **CloudWatch Logs** | ~2 GB ingestion + 30-day retention | `$0.00` (5 GB ingestion/storage free) | `~$1.10 / mo` |
| **S3 Terraform State** | < 10 MB versioned state + lockfiles | `$0.00` (5 GB included) | `~$0.05 / mo` |
| **AWS SSM & IAM OIDC** | Standard instance management & federation | `$0.00` (Always free) | `$0.00 / mo` |
| **Data Transfer Out** | ~10 GB/mo outbound HTTP responses | `$0.00` (100 GB/mo included) | `~$0.90 / mo` |
| **Estimated Total** | | **`$0.00 / mo`** | **`~$10.60 / mo`** |

---

## 10. What I Would Improve With More Time

1. **HTTPS Termination & Zero-Downtime Cloud ALB:** Place an Application Load Balancer with an ACM TLS certificate in front of an Auto Scaling Group so TLS is terminated cleanly and rolling instance replacements occur with zero dropped packets.
2. **Distributed Tracing with OpenTelemetry & Grafana Tempo:** Instrument FastAPI with `opentelemetry-instrumentation-fastapi` and export traces to Tempo so Grafana can jump directly from an error exemplar in Prometheus/Loki to a full span waterfall.
3. **In-Cluster Kubernetes Monitoring & Admission Policy:** Deploy `kube-prometheus-stack` inside Kubernetes and enforce Cosign image signature verification via Kyverno before pods are scheduled.
4. **Automated Secret Rotation:** Integrate External Secrets Operator (ESO) with AWS Secrets Manager for automated credential rotation in EKS.

---

## 11. AI Tooling Usage Note

AI assistants (Google Gemini and Antigravity) were used as productivity accelerators to scaffold boilerplate YAML/HCL configurations, Grafana dashboard JSON layouts, and initial unit test cases. Every file in this repository was manually reviewed, adjusted for security and low-cardinality best practices, and locally verified (`ruff`, `pytest`, `hadolint`, `shellcheck`, `docker compose`, `terraform validate`, and `kind` rollout/rollback tests) so I can explain and defend every architectural decision in detail.

---

## 12. Required GitHub Secrets & Variables (`.github/workflows/deploy.yml`)

| Type | Name | Purpose |
| --- | --- | --- |
| **Secret** | `AWS_ROLE_TO_ASSUME` | GitHub OIDC IAM Role ARN for passwordless AWS authentication |
| **Variable** | `AWS_REGION` | Target AWS region (e.g., `us-east-1`) |
| **Variable** | `EC2_INSTANCE_ID` | Target EC2 instance ID from `terraform output -raw instance_id` (SSM deploy runs when set) |

---

## 13. Verified Terraform Evidence

> **Note:** Production AWS Free Tier Terraform (`terraform/`, S3 state locking, IMDSv2, least-privilege IAM, CloudWatch Logs retention) passed `terraform fmt -check -recursive` and `terraform validate`, and was executed end-to-end locally via **LocalStack 3.8** (`Plan: 7 to add` -> `Apply complete! Resources: 7 added` -> `Destroy complete! Resources: 7 destroyed`).

---

## 14. Bonus Features Implemented & Verification

1. **Alertmanager with Slack/Discord Routing (`observability/alertmanager/alertmanager.yml`):**
   * Runs `prom/alertmanager:v0.27.0` strictly on `devops_internal_net` (`expose: ["9093"]`, zero host ports) with severity-based routing, grouping, and critical-inhibits-warning rules.
   * Verify config: `docker exec devops-alertmanager amtool check-config /etc/alertmanager/alertmanager.yml`
2. **Webhook Alerts in `scripts/system_health.sh` (`ALERT_WEBHOOK_URL`):**
   * Sends Slack/Discord-compatible JSON payloads on warning/critical exits and fails safely (`|| true`) if unreachable.
   * Example: `ALERT_WEBHOOK_URL="https://hooks.slack.com/services/T000/B000/XXXX" ./scripts/system_health.sh --disk 80`
3. **CycloneDX SBOM & Keyless OIDC Cosign Signing (`.github/workflows/deploy.yml`):**
   * Generates `sbom-cyclonedx.json` via `anchore/sbom-action@v0.24.4` (uploaded as a workflow artifact) and signs the pushed multi-arch GHCR digest keylessly via Sigstore Cosign.
   * Verify signature:
     ```bash
     cosign verify \
       --certificate-oidc-issuer "https://token.actions.githubusercontent.com" \
       --certificate-identity-regexp "https://github.com/thesabbirbd/production-devops-blueprint/.github/workflows/deploy.yml@refs/heads/main" \
       ghcr.io/thesabbirbd/production-devops-blueprint:v1.0.0
     ```
4. **Kubernetes Helm v3 Chart with Staging & Production Values (`helm/devops-app/`):**
   * Packages Deployment, ConfigMap, Service, Ingress, and HPA with `values-staging.yaml` and `values-production.yaml` (zero plaintext secrets; references runtime `existingSecret`).
   * Verify locally: `make helm-lint`
5. **Ansible Server Hardening & Health Automation Playbook (`ansible/`):**
   * Idempotent playbook (`ansible/playbook.yml`) applying OS security updates, SSH hardening, UFW/fail2ban setup, and deploying `system_health.sh` + `system-health.timer`.
   * Verify syntax: `ansible-playbook --syntax-check -i ansible/inventory.ini.example ansible/playbook.yml`
