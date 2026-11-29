# AI Inference Lab — Hands-on Terraform on Google Cloud

A hands-on lab that builds a working AI inference service on Google Cloud in six phases, all in Terraform. Each phase adds one layer: foundation, networking, Cloud Run, IAM and secrets, a global load balancer, then monitoring. Every phase has its own branch, so you can build along step by step and check your work against ours. Design notes sit next to the code and explain why we made each choice.

> By the end you'll have defined about 30 cloud resources as code. You'll deploy into your own Google Cloud project, which may incur charges; tear it down with `terraform destroy` when you're done (see [Teardown / Cost Control](#-teardown--cost-control)).

---

## Architecture

```
                            ┌─────────────────────────────────┐
                            │         Internet / Users        │
                            └──────────────┬──────────────────┘
                                           │
                                    ┌──────▼──────┐
                                    │  Global IP  │  34.x.x.x (anycast)
                                    │  (anycast)  │
                                    └──────┬──────┘
                                           │
                              ┌────────────▼────────────┐
                              │   Forwarding Rules      │
                              │  :443 → HTTPS Proxy     │
                              │  :80  → HTTP→HTTPS 301  │
                              └────────────┬────────────┘
                                           │
                              ┌────────────▼────────────┐
                              │  Target HTTPS Proxy     │
                              │  (SSL termination)      │
                              │  Google-managed cert    │
                              └────────────┬────────────┘
                                           │
                              ┌────────────▼────────────┐
                              │       URL Map           │
                              │  (L7 routing rules)     │
                              └────────────┬────────────┘
                                           │
                              ┌────────────▼────────────┐
                              │    Backend Service      │
                              │  CDN · Cloud Armor · Logs│
                              └────────────┬────────────┘
                                           │
                              ┌────────────▼────────────┐
                              │   Serverless NEG        │
                              │  (Cloud Run bridge)     │
                              └────────────┬────────────┘
                                           │
                    ┌──────────────────────▼──────────────────────┐
                    │              Cloud Run Service               │
                    │  ┌─────────────────────────────────────────┐ │
                    │  │  ai-inference-api                       │ │
                    │  │  • 1 vCPU / 512Mi RAM                  │ │
                    │  │  • Scale 0→3 instances                 │ │
                    │  │  • Dedicated service account            │ │
                    │  │  • Secrets injected at runtime          │ │
                    │  └─────────────────────────────────────────┘ │
                    └─────────────────────┬───────────────────────┘
                                          │
          ┌───────────────┬───────────────┼───────────────┐
          ▼               ▼               ▼               ▼
    ┌──────────┐   ┌──────────┐   ┌──────────┐   ┌──────────────┐
    │  Secret  │   │   IAM    │   │   VPC    │   │  Monitoring  │
    │ Manager  │   │ (least   │   │ Custom   │   │  • Uptime    │
    │ (API key)│   │ privilege)│  │ + subnet │   │  • Latency   │
    └──────────┘   └──────────┘   └──────────┘   │  • Errors    │
                                                  │  • Scaling   │
                                                  └──────────────┘
```

---

## Prerequisites

| Tool | Version | Install |
|------|---------|---------|
| **Terraform** | ≥ 1.5.0 | [terraform.io](https://developer.hashicorp.com/terraform/install) |
| **gcloud CLI** | Latest | [cloud.google.com/sdk](https://cloud.google.com/sdk/docs/install) |
| **GCP Project** | With billing | [console.cloud.google.com](https://console.cloud.google.com) |

```bash
# Authenticate
gcloud auth login
gcloud auth application-default login
gcloud config set project YOUR_PROJECT_ID
```

---

## Quick Start

```bash
git clone https://github.com/westailabs/ai-inference-lab.git
cd ai-inference-lab

# Configure your project
cp example.tfvars terraform.tfvars
# Edit terraform.tfvars with your project_id, region, etc.

# Deploy everything
terraform init
terraform plan
terraform apply
```

---

## Phase-by-Phase Walkthrough

### Phase 1 — Foundation (`phase/1-foundation`)

**Files:** `provider.tf` · `versions.tf` · `variables.tf` · `main.tf`

**What it builds:**
- Provider configuration with default labels for cost tracking
- Terraform version pinning (`>= 1.5.0`, Google provider `~> 5.0`)
- Parameterized variables with sensible dev defaults
- Enables 6 GCP APIs declaratively (`for_each` over a set)

**Why it matters:** Every Terraform project needs a solid foundation — pinned versions prevent breaking changes, variables make configs reusable, and declarative API enablement means `terraform apply` on a fresh project just works.

---

### Phase 2 — Networking (`phase/2-networking`)

**File:** `network.tf`

**What it builds:**
- Custom VPC (never use the default in production)
- Subnet (`10.0.1.0/24`) with Private Google Access
- Firewall: allow health checks from GCP LB ranges
- Firewall: allow internal VPC traffic
- VPC Access Connector (scaffolded, disabled — health check quota issue)

**Why it matters:** Custom networking gives explicit control over routing, firewall rules, and access patterns. Private Google Access lets serverless resources reach GCP APIs without public IPs, reducing attack surface.

---

### Phase 3 — Cloud Run (`phase/3-cloud-run`)

**File:** `cloudrun.tf`

**What it builds:**
- Cloud Run v2 service with configurable container image
- Scale-to-zero (0→3 instances) for cost savings
- Resource limits: 1 vCPU / 512Mi RAM
- Secrets injected as environment variables at runtime
- Public access via IAM (`allUsers → roles/run.invoker`)

**Why it matters:** Cloud Run is ideal for stateless AI inference — fully managed, scales to zero, pay per request. Secrets come from Secret Manager (never baked into images), and `cpu_idle=true` releases CPU between requests to reduce cost.

---

### Phase 4 — IAM & Secrets (`phase/4-iam-secrets`)

**Files:** `iam.tf` · `secrets.tf`

**What it builds:**
- Dedicated service account (`ai-inference-runner`)
- Least-privilege IAM: secretAccessor + logWriter + metricWriter
- Secret Manager secret with `ignore_changes` on secret data
- Sensitive variable handling (`sensitive = true`)

**Why it matters:** The default compute service account has Editor role — way too broad. Each service gets its own SA with only the permissions it needs. Secret values are managed outside Terraform (via gcloud/CI/CD) so they never appear in state files.

---

### Phase 5 — Global Load Balancer (`phase/5-load-balancer`)

**File:** `loadbalancer.tf`

**What it builds:**
- Global anycast IP address
- Serverless NEG bridging the LB to Cloud Run
- Backend service with logging (sample rate 1.0 for dev)
- URL map for L7 routing
- Google-managed SSL certificate (auto-provisioned, auto-renewed)
- HTTPS proxy for SSL termination
- HTTP→HTTPS redirect (301 Moved Permanently)

**Why it matters:** The 5-layer GCP LB stack (IP → Forwarding Rule → Proxy → URL Map → Backend) gives you custom domains, SSL, Cloud Armor WAF, CDN, and multi-region routing. Cloud Run's built-in URL works for dev but production needs these controls.

**The 5 layers:**
1. **Global IP** — anycast, nearest Google edge POP
2. **Forwarding Rule** — port → target proxy
3. **Target HTTPS Proxy** — terminates SSL → URL map
4. **URL Map** — routing → backend service
5. **Backend Service** — → NEG → Cloud Run

---

### Phase 6 — Monitoring & Alerting (`phase/6-monitoring`)

**File:** `monitoring.tf`

**What it builds:**
- Email notification channel (extensible to PagerDuty/Slack)
- Global uptime check (probes from USA, Europe, Asia Pacific)
- Alert: uptime failure (multi-region consensus)
- Alert: P95 latency > 5s
- Alert: 5xx error rate > 5%
- Alert: instance count approaching max (scaling pressure)
- Log-based metric: cold start tracking
- Embedded runbooks in alert documentation

**Why it matters:** Observability is three pillars — metrics, logs, traces. Alerts defined as code are version-controlled and reproducible. Embedded runbooks reduce MTTR by giving on-call engineers actionable steps, not just "it's broken."

---

## Cost Estimate

This lab deploys into your own Google Cloud project and **may incur charges**. If we leave the load balancer running, we pay for it even when no one is sending traffic. Destroy the stack with `terraform destroy` when you're done.

The figures below are approximate, in USD, as of November 2026, for the resources defined in these Terraform files, left idle (no request traffic) in `us-central1`. Prices change — check the linked pricing pages before you apply.

**Idle total if we leave the full stack running: about $18/month.** That is the two global forwarding rules. A static IP attached to those rules is not billed. Cloud Run at scale-to-zero is not billed when it has no requests. Traffic, if we send any, adds load-balancer data processing and Cloud Run usage.

| Resource | In this lab | Approx. idle cost |
|----------|-------------|-------------------|
| **Forwarding rules** | Two global rules (HTTP + HTTPS) | About **$18/month** ($0.025/hour for the first five rules *together*, not per rule) |
| **Global static IP** | Attached to those forwarding rules | **No charge** while attached. An unattached reserved IP is $0.01/hour (about $7.30/month). |
| **LB data processing** | Only when there is traffic | $0.008/GiB in and out in `us-central1`; $0 when idle |
| **SSL certificate** | One Google-managed cert | No charge |
| **Cloud Run** | `min_instance_count = 0`, scale to zero | **$0** when there are no requests. Traffic is billed per request; a documented monthly allotment is 2 million requests, 180,000 vCPU-seconds, and 360,000 GiB-seconds (request-based billing, `us-central1`). |
| **Secret Manager** | 1 secret, 1 active version | $0 at this scale (documented allotment: 6 active versions and 10,000 access operations per month, per billing account) |
| **Monitoring / alerts** | 4 alert policies, 1 email channel, 1 uptime check every 5 minutes from 3 regions (~26,000 executions/month), 1 log-based metric | $0 at this scale. Google Cloud metrics are non-chargeable. Uptime checks have a documented allotment of 1 million executions per project per month. This is not "always free." |
| **VPC / subnet / firewall** | Custom VPC, one subnet, two VPC firewall rules | No hourly charge. [VPC firewall rules are free of charge](https://cloud.google.com/firewall/pricing). Data transfer is billed if we send traffic. |
| **IAM / service account** | One dedicated service account and role bindings | No charge ([IAM API use is free of charge](https://cloud.google.com/iam/pricing)) |

Pricing pages (as of November 2026):

- [Cloud Load Balancing](https://cloud.google.com/load-balancing/pricing) — forwarding rules and data processing
- [VPC network pricing](https://cloud.google.com/vpc/network-pricing) — external IP addresses
- [VPC pricing](https://cloud.google.com/vpc/pricing) — Google-managed SSL certificates (no charge)
- [Cloud Run](https://cloud.google.com/run/pricing)
- [Secret Manager](https://cloud.google.com/secret-manager/pricing)
- [Google Cloud Observability](https://cloud.google.com/stackdriver/pricing) — Monitoring and uptime checks
- [Cloud NGFW / VPC firewall](https://cloud.google.com/firewall/pricing)
- [IAM](https://cloud.google.com/iam/pricing)

---

## 💸 Teardown / Cost Control

### What costs money when idle

| Resource | Idle cost | Why |
|----------|-----------|-----|
| **Forwarding rules** (×2) | About **$18/month** ($0.025/hour for the first five rules together) | Hourly charge while the rules exist, even with no traffic |
| **Global static IP** | **No charge** while attached to the forwarding rules | An unattached reserved IP is $0.01/hour (about $7.30/month) |
| **SSL certificate** | No charge | Google-managed |
| **Cloud Run** | **$0** when idle | Scales to zero; no requests means no compute charge |
| **VPC / firewall / subnet** | No hourly charge | VPC firewall rules are free of charge; data transfer is separate |
| **Secret Manager** | $0 at this scale | 1 active version, within the 6-version monthly allotment |
| **Monitoring / alerts** | $0 at this scale | Within documented allotments; check the pricing page |
| **IAM / service account** | No charge | IAM API use is free of charge |

> **Bottom line:** If we leave the load balancer running, expect about **$18/month**, even with no traffic. These figures are approximate, as of November 2026 — check the pricing pages. Destroy the stack when you're done.

### Option 1: Full teardown (recommended after lab sessions)

```bash
cd ai-inference-lab
terraform destroy
# Type "yes" when prompted — destroys about 30 resources
```

Rebuild anytime with `terraform apply` — takes ~3 minutes.

### Option 2: Partial teardown (destroy only the expensive LB)

Keep Cloud Run, VPC, IAM, secrets, and monitoring, but remove the load balancer (that is the ~$18/month charge):

```bash
# Destroy only the LB resources (stops the ~$18/mo forwarding-rule charge)
terraform destroy \
  -target=google_compute_global_forwarding_rule.https \
  -target=google_compute_global_forwarding_rule.http_redirect \
  -target=google_compute_target_https_proxy.default \
  -target=google_compute_target_http_proxy.redirect \
  -target=google_compute_url_map.default \
  -target=google_compute_url_map.http_redirect \
  -target=google_compute_backend_service.default \
  -target=google_compute_region_network_endpoint_group.cloud_run_neg \
  -target=google_compute_managed_ssl_certificate.default \
  -target=google_compute_global_address.default
```

Your Cloud Run service stays live at its `*.run.app` URL — just no custom domain or LB.

To rebuild the LB later:
```bash
terraform apply  # Terraform recreates only the missing resources
```

### Option 3: Verify what's running (cost audit)

```bash
# Check current Terraform resource count
terraform state list | wc -l

# A global IP attached to a forwarding rule is not billed;
# an unattached reserved IP is $0.01/hr (about $7.30/mo)
terraform state show google_compute_global_address.default 2>/dev/null && \
  echo "ℹ️  Global IP is reserved — no charge while attached to a forwarding rule" || \
  echo "✅ No global IP reserved"

# Two forwarding rules still cost $0.025/hr together (~$18/mo)
terraform state list | grep forwarding_rule && \
  echo "⚠️  Forwarding rules are up — about $0.025/hr (~$18/mo) for the first five rules in this project" || \
  echo "✅ No forwarding rules — no forwarding-rule charge"
```

> **Tip:** Set a Cloud Billing budget alert so you notice if something is left running.

---

## Architecture Decisions & Trade-offs

| Decision | Rationale | Trade-off |
|----------|-----------|-----------|
| Cloud Run over GKE | Stateless API, auto-scaling, zero ops | No GPU support, cold starts |
| Custom VPC over default | Explicit firewall control, Private Google Access | More config to manage |
| Scale-to-zero | Near-zero cost when idle | Cold start latency (~2-5s) |
| `cpu_idle = true` | Reduces cost between requests | Higher latency for bursty traffic |
| Google-managed SSL | Zero maintenance, auto-renewal | Requires DNS pointing to LB |
| `EXTERNAL_MANAGED` LB | Envoy-based, advanced routing | Newer — less community docs |
| Local Terraform state | Simple for solo dev | No locking, no team collaboration |
| VPC Connector disabled | Avoided health check quota issue | Cloud Run can't reach private VPC resources |

---

## Design notes

Extracted from `LAB NOTE:` comments across all `.tf` files:

### 🏗️ Foundation & Providers
- Provider block sets project/region defaults — avoids repetition
- Pin provider versions (`~> 5.0`) to prevent breaking changes
- `required_version` prevents running with incompatible Terraform
- Start with local state for prototyping, migrate to GCS for teams
- Variables with descriptions = self-documenting code

### 🌐 Networking
- **Always** custom VPC — never use the default in production
- `auto_create_subnetworks = false` for explicit subnet control
- Private Google Access lets resources reach GCP APIs without external IPs
- Default deny-all ingress, explicit allow rules scoped by tag/SA
- VPC connectors bridge serverless (Cloud Run) into private networks

### 🐳 Cloud Run & Containers
- Cloud Run = fully managed, scales to zero, pay per request
- Cloud Run vs GKE: Cloud Run for stateless APIs, GKE for complex workloads
- Tune concurrency based on model size (classifier: ~80, LLM: 1-4)
- `cpu_idle=true` releases CPU when not processing — reduces cost
- For internal APIs: require IAM auth. For public: auth at app layer

### 🔐 IAM & Security
- **Never use the default compute service account** (has Editor role)
- Each service gets its own SA with only needed permissions
- Secret Manager stores secrets; Terraform creates the container
- `ignore_changes` on secret_data prevents overwriting rotated secrets
- Mark variables `sensitive = true` to hide from plan output

### ⚖️ Load Balancing
- **5-layer stack:** IP → Forwarding Rule → Proxy → URL Map → Backend
- Global anycast IP = traffic hits nearest Google edge POP
- Serverless NEG bridges traditional LB to Cloud Run
- `EXTERNAL_MANAGED` (envoy-based) over legacy `EXTERNAL`
- Cloud Armor attaches at backend service level for WAF/DDoS
- Multi-region: deploy Cloud Run per region, NEG per region, LB routes automatically
- Canary: Cloud Run revision traffic splitting or URL map weighted backends

### 📊 Monitoring & Observability
- Three pillars: metrics, logs, traces
- Key SLIs: availability (uptime checks), latency (P95), error rate (5xx ratio)
- Alert on P95 latency — P50 hides tail latency
- Use error **ratios**, not raw counts (10/100 ≠ 10/100,000)
- Embed runbooks in alert documentation for faster MTTR
- Alert at 80% of max instances as early warning
- Cold starts: track with log-based metrics, mitigate with `min_instance_count > 0`
- SLOs: 99.9% availability, P95 < 2s, error rate < 0.1% over 30-day window
- Severity routing: PagerDuty for P1, Slack for P2, email for info

### Production upgrades (what we'd add next)
- Remote state backend (GCS with locking)
- Cloud Armor WAF security policy
- Cloud CDN on backend service (for idempotent GET requests)
- Multi-region Cloud Run deployment
- Artifact Registry for container images
- CI/CD pipeline for Terraform (atlantis or GitHub Actions)
- Billing budget alerts via Terraform
- OpenTelemetry instrumentation for distributed tracing

---

## Project Structure

```
ai-inference-lab/
├── provider.tf          # GCP provider config + default labels
├── versions.tf          # Terraform + provider version pins
├── variables.tf         # Parameterized inputs (project, region, etc.)
├── main.tf              # Phase 1: API enablement
├── network.tf           # Phase 2: VPC, subnets, firewalls
├── cloudrun.tf          # Phase 3: Cloud Run service
├── iam.tf               # Phase 4: Service accounts, IAM bindings
├── secrets.tf           # Phase 4: Secret Manager
├── loadbalancer.tf      # Phase 5: Global HTTPS LB (11 resources)
├── monitoring.tf        # Phase 6: Alerts, uptime checks, metrics
├── example.tfvars       # Safe-to-share variable template
├── docs/
│   ├── architecture.md              # Detailed resource reference
│   ├── AI_INSIGHTS.md               # Change control & lessons learned
│   ├── terraform/
│   │   ├── design-rationale.md      # Why we made the design choices
│   │   └── troubleshooting.md       # Common errors and how we fixed them
│   └── gcp/
│       └── networking-reference.md  # VPC, firewall, and LB networking notes
└── .gitignore           # Ignores .tfstate, .tfvars, .terraform/
```

---

## Branch Structure

Each phase is preserved as a branch for step-by-step review:

```
main                    ← Full project (all 6 phases)
phase/1-foundation      ← Provider, versions, variables, APIs
phase/2-networking      ← VPC, subnet, firewalls
phase/3-cloud-run       ← Cloud Run service deployment
phase/4-iam-secrets     ← IAM + Secret Manager
phase/5-load-balancer   ← Global HTTPS load balancer
phase/6-monitoring      ← Alerts, uptime checks, metrics
```

---

## Teardown / Cost Control

The full walkthrough, cost table, and pricing-page links are in [Teardown / Cost Control](#-teardown--cost-control) above. In short: this lab may incur charges. If we leave the load balancer running, the two forwarding rules cost about **$18/month** even with no traffic (approximately, as of November 2026 — check the pricing pages). A static IP attached to those rules is not billed. Destroy the stack when you're done.

**Full teardown** (removes everything):
```bash
terraform destroy
# Type "yes" when prompted — destroys about 30 resources
```

**Partial teardown** (keep Cloud Run, remove the load balancer):
```bash
# The two forwarding rules cost about $18/mo even idle; the attached IP is not billed
terraform destroy -target=google_compute_global_forwarding_rule.https \
  -target=google_compute_global_forwarding_rule.http_redirect \
  -target=google_compute_target_https_proxy.default \
  -target=google_compute_target_http_proxy.redirect \
  -target=google_compute_url_map.default \
  -target=google_compute_url_map.http_redirect \
  -target=google_compute_backend_service.default \
  -target=google_compute_region_network_endpoint_group.cloud_run_neg \
  -target=google_compute_global_address.default \
  -target=google_compute_managed_ssl_certificate.default
```

**What costs money when idle:**
| Resource | Idle cost | Notes |
|----------|-----------|-------|
| Forwarding rules (×2) | About **$18/month** | $0.025/hour for the first five rules together, not per rule |
| Global static IP | No charge while attached | Unattached reserved IPs are $0.01/hour (about $7.30/month) |
| Cloud Run | **$0** when idle | Scales to zero |
| VPC / firewall | No hourly charge | VPC firewall rules are free of charge |
| Secret Manager | $0 at this scale | 1 active version, within the 6-version allotment |
| Monitoring | $0 at this scale | Within documented allotments; check the pricing page |

**To rebuild after teardown:**
```bash
terraform plan -out=tfplan
terraform apply tfplan
```

---

## License

MIT — built for learning. Use it, fork it, make it yours.
