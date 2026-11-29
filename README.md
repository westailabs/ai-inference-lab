# AI Inference Lab — Hands-on Terraform on Google Cloud

A hands-on lab that builds a working AI inference service on Google Cloud in six phases, all in Terraform. Each phase adds one layer: foundation, networking, Cloud Run, IAM and secrets, a global load balancer, then monitoring. Every phase has its own branch, so you can build along step by step and check your work against ours. Design notes sit next to the code and explain why we made each choice.

> This branch is **phase 6 — monitoring**. By the end of the lab you'll have defined about 30 cloud resources as code. Applying what's on this branch deploys into your own Google Cloud project and **may incur charges**; tear it down with `terraform destroy` when you're done (see [Cost](#cost)).

---

## Phases

| Branch | Phase | Resources |
|--------|-------|-----------|
| `phase/1-foundation` | API enablement, provider config | versions, provider, variables, APIs |
| `phase/2-networking` | VPC, subnet, firewalls | network.tf |
| `phase/3-cloud-run` | Cloud Run service | cloudrun.tf |
| `phase/4-iam-secrets` | Service account, IAM, Secret Manager | iam.tf, secrets.tf |
| `phase/5-load-balancer` | Global HTTP(S) LB, SSL, NEG | loadbalancer.tf |
| `phase/6-monitoring` | Alerts, uptime checks, log metrics | monitoring.tf |

## Usage

```bash
# Switch to any phase to see what changed
git checkout phase/3-cloud-run
git diff phase/2-networking..phase/3-cloud-run

# Apply
terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

## Cost

This branch deploys into your own Google Cloud project and **may incur charges**. The figures below are approximate, in USD, as of November 2026, for the resources defined in this branch's Terraform files, left idle (no request traffic) in `us-central1`. Prices change — check the linked pricing pages before you apply. Destroy the stack with `terraform destroy` when you're done.

**Idle total if we leave this branch's stack running: about $18/month.** That is the two global forwarding rules. A static IP attached to those rules is not billed. Cloud Run at scale-to-zero is not billed when it has no requests. Traffic, if we send any, adds load-balancer data processing and Cloud Run usage.

| Resource | In this lab | Approx. idle cost |
|----------|-------------|-------------------|
| **Forwarding rules** | Two global rules (HTTP + HTTPS) | About **$18/month** ($0.025/hour for the first five rules *together*, not per rule) |
| **Global static IP** | Attached to those forwarding rules | **No charge** while attached. An unattached reserved IP is $0.01/hour (about $7.30/month). |
| **LB data processing** | Only when there is traffic | $0.008/GiB in and out in `us-central1`; $0 when idle |
| **SSL certificate** | One Google-managed cert | No charge |
| **API enablement** | Six GCP APIs enabled declaratively | No hourly charge for enabling APIs |
| **VPC / subnet / firewall** | Custom VPC, one subnet, two VPC firewall rules | No hourly charge. VPC firewall rules are free of charge. Data transfer is billed if we send traffic. |
| **Cloud Run** | `min_instance_count = 0`, scale to zero | **$0** when there are no requests. Traffic is billed per request; a documented monthly allotment is 2 million requests, 180,000 vCPU-seconds, and 360,000 GiB-seconds (request-based billing, `us-central1`). |
| **Secret Manager** | 1 secret, 1 active version | $0 at this scale (documented allotment: 6 active versions and 10,000 access operations per month, per billing account) |
| **IAM / service account** | One dedicated service account and role bindings | No charge (IAM API use is free of charge) |
| **Monitoring / alerts** | 4 alert policies, 1 email channel, 1 uptime check every 5 minutes from 3 regions (~26,000 executions/month), 1 log-based metric | $0 at this scale. Google Cloud metrics are non-chargeable. Uptime checks have a documented allotment of 1 million executions per project per month. This is not "always free." |

Pricing pages (as of November 2026):

- [Cloud Load Balancing](https://cloud.google.com/load-balancing/pricing) — forwarding rules and data processing
- [VPC network pricing](https://cloud.google.com/vpc/network-pricing) — external IP addresses
- [VPC pricing](https://cloud.google.com/vpc/pricing) — Google-managed SSL certificates (no charge)
- [Cloud Run](https://cloud.google.com/run/pricing)
- [Secret Manager](https://cloud.google.com/secret-manager/pricing)
- [Google Cloud Observability](https://cloud.google.com/stackdriver/pricing) — Monitoring and uptime checks
- [Cloud NGFW / VPC firewall](https://cloud.google.com/firewall/pricing)
- [IAM](https://cloud.google.com/iam/pricing)

## Design notes

Every `.tf` file contains design notes next to the code (`DESIGN TOPIC:`, `LAB NOTE:`, and where present `DESIGN DETAIL:` and `LAB QUICK REFERENCE`) that explain why we made each choice.
