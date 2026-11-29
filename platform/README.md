# `platform/`: Grocery Hub Stage & Production Stack (`asia-south1`)

Terraform stack for the Grocery Hub application platform in Mumbai (`asia-south1`) with cross-region backups in Delhi
(`asia-south2` for production), built per [`../GOOGLE_CLOUD_DEPLOYMENT_PLAN.md`](../GOOGLE_CLOUD_DEPLOYMENT_PLAN.md) and
Phase 1 of the launch plan.

Catalog image storage and processing remain in [`../catalog-media/`](../catalog-media/) (`us-central1`).

## Why VPC + Private Service Access + Direct VPC Egress (instead of public IP or a VPC Connector)

Task 1.2 asks us to choose between **VPC + Private Service Access** and the **Cloud SQL connector over IAM/public IP**
and explain why:

| Approach | Public IP on Cloud SQL? | Fixed networking cost | Works for `psql` (`flyway-inventory.sh`)? | Passes `tools/cost-guard.py`? |
|---|---|---|---|---|
| **Chosen: VPC + Private Service Access + Cloud Run Direct VPC Egress (`gen2`, `PRIVATE_RANGES_ONLY`)** | **No** (`ipv4_enabled = false`) | **$0.00 / month** | **Yes** (`grocery-hub-flyway-inventory` Cloud Run job) | **Yes** |
| Serverless VPC Access Connector | No | ~$15–30 / month (2+ always-on `e2-micro` VMs) | Yes | Blocked (`vpc-connector`) |
| Cloud SQL Auth Proxy over public IP | Yes (`ipv4_enabled = true`) | $0.00 / month | Needs proxy binary in every job | Yes |

Choosing **Private Service Access + Cloud Run Gen2 Direct VPC Egress** gives us:
1. **Zero public IP exposure** on Cloud SQL (`ipv4_enabled = false`, `ssl_mode = ENCRYPTED_ONLY`, `cloudsql.iam_authentication = on`).
2. **Zero fixed networking charges** — no Serverless VPC Connector and no Cloud NAT (`egress = PRIVATE_RANGES_ONLY` routes `10.x` private traffic to Cloud SQL while outbound HTTPS to Google/Anthropic APIs uses Cloud Run's default internet path).
3. **Standard TLS PostgreSQL access** for both Spring Boot (`grocery-hub-channel-api`, `grocery-hub-dummy-gateway`, `api-migrate`) and the `psql`-based `grocery-hub-flyway-inventory` verification job.

## What this stack creates

| Resource | Stage (`environment = "stage"`) | Production (`environment = "prod"`) |
|---|---|---|
| **Artifact Registry** | `grocery-hub` in `asia-south1`, keeps newest 10 versions | Same |
| **VPC & Peering** | `grocery-hub-stage-vpc` + `/24` subnet + Private Service Access | `grocery-hub-prod-vpc` + `/24` subnet + Private Service Access |
| **Cloud SQL PG 16** | Enterprise, `db-custom-1-3840`, `ZONAL`, 10 GB SSD (cap 20 GB), 3d backups + PITR, query logging off | Enterprise, `db-custom-2-7680`, `ZONAL`, 20 GB SSD (cap 50 GB), 7d backups + PITR copied to `asia-south2` |
| **Cloud Scheduler** | Stops DB at 21:00 IST Mon–Fri; starts at 08:00 IST Mon–Fri; off all weekend (~61% savings) | None (runs 24×7) |
| **Secret Manager** | 8 empty secret containers in `asia-south1` (values added out of band; zero secrets in `tfstate`) | Replicated across `asia-south1` + `asia-south2` |
| **Service Accounts** | `api-runtime`, `api-migrate`, `console-site`, `storefront-site`, `assistant-runtime`, `gateway-runtime`, `cloudbuild-deployer`, `db-scheduler` (least privilege, zero keys) | Same |
| **Cloud Run Services** | `grocery-hub-channel-api`, `grocery-hub-dummy-gateway`, `grocery-hub-assistant` — all `min-instances=0`, `gen2`, UTC JVM, `/actuator` locked to `health,info` | API (`min=1`, `max=4`) + Assistant (`min=0`); dummy gateway off |
| **Cloud Run Jobs** | `grocery-hub-channel-api-migrate`, `grocery-hub-flyway-inventory` | Same |
| **Pub/Sub** | Only consumer-backed topics: `grocery.order.lifecycle` + media topics, with DLQs | Same |
| **Monitoring & Budget** | $35 budget (50/90/100% alerts), `/actuator/health` uptime check, 5xx > 5% alert, `api-migrate` failure alert | $230 budget + same alerts |
| **Est. Monthly Cost** | **~$25–32 / month** (under the $35 stage limit) | **~$185–205 / month** |

## Workflow

1. **Bootstrap (once per project, after owner approval):**
   ```bash
   PROJECT_ID=groceryhub-stage ./scripts/bootstrap.sh
   ```
2. **Add secret versions out of band (never in files or Terraform state):**
   ```bash
   for s in channel-api-db-password channel-api-jwt-secret gateway-api-key gateway-signing-secret \
            google-maps-server-api-key geo-subject-salt assistant-anthropic-api-key otp-provider-config; do
     gcloud secrets versions add "$s" --project=groceryhub-stage --data-file=-
   done
   ```
3. **Plan + Cost Guard (safe, read-only):**
   ```bash
   ./scripts/plan.sh
   ```
4. **Apply (only after showing the plan & cost guard output and receiving owner approval):**
   ```bash
   ./scripts/apply.sh
   ./scripts/verify.sh
   ```

## Offline Tests (zero credentials, zero cost)

```bash
docker run --rm -v "$PWD/..":/w -w /w/platform --entrypoint sh hashicorp/terraform:1.9.8 \
  -c "terraform init -backend=false && terraform fmt -check -recursive && terraform validate && terraform test"
```

