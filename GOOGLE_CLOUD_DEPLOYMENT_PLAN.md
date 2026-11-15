# Grocery Hub on Google Cloud — Deployment Plan (regions, services, cost)

**Version:** 1.0.0 (proposed)
**Date:** 2026-11-15
**Audience:** solution architects, DevOps, engineering and business leads deciding the production setup
**Scope:** the whole platform: API, operator console, web storefront, database, messaging, media, background jobs. The mobile apps ship through the app stores and EAS, not Google Cloud.
**Replaces:** the region choices in `DEPLOYMENT_STRATEGY.md` ("Region": us-central1) and `grocery-hub-channel-api/docs/cloud-deployment/devops-runbook.md` (asia-south1) for **the API and database**. The catalog and media choices in `DEPLOYMENT_STRATEGY.md` stay as they are (§4.4).

---

## 1. Recommendation in one page

**Run the API and its database together in Mumbai (`asia-south1`). Keep backups in Delhi (`asia-south2`). Serve the web apps from a CDN.** Everything scales down when idle except two things:
- in production: the database, plus one API instance kept running;
- in stage: only a small database that is switched off outside working hours.

| Piece | Where | How | Approx. monthly cost |
|---|---|---|---|
| API (`grocery-hub-channel-api`) | **asia-south1** | Cloud Run. Prod: 1 instance always on (1 vCPU, 2 GiB), up to 4 | ~$55–60 prod · ~$0–5 stage |
| Database | **asia-south1** | Cloud SQL for PostgreSQL 15/16, Enterprise. Prod: 2 vCPU / 7.5 GB, zonal, point-in-time recovery, backups copied to asia-south2. HA later | ~$125 prod (~$95 with a 1-year commitment) · ~$20–25 stage |
| Operator console + web storefront (static SPAs) | global CDN | Firebase Hosting (one site per app or tenant); `/api` rewritten to Cloud Run in asia-south1 | ~$0–5 |
| Messaging | global | Pub/Sub, only topics that have a consumer (existing rule) | ~$0 |
| Catalog images | us-central1 (unchanged) | Cloud Storage; 100 GB a month of egress free from US regions | ~$0–2 |
| Secrets, images, logs, monitoring | asia-south1 | Secret Manager, Artifact Registry, Cloud Logging (SQL logs off), Cloud Monitoring | ~$2–5 |
| Custom domain + firewall for the API (when going public) | global | External Application Load Balancer + Cloud Armor | ~$20–25 (phase 2) |
| **Total, production at launch** | | | **~$190–230 a month** (about ₹16,000–19,500) |
| **Total, stage** | | | **~$25–35 a month** |

Prices are approximate list prices before tax (USD; ₹ at about 85 to the dollar). Confirm them in the [Google Cloud pricing calculator](https://cloud.google.com/products/calculator) before ordering.

---

## 2. Today's setup and what's wrong with it

| Service | Region today | Problem |
|---|---|---|
| API (stage), Cloud Run | europe-west1 (Belgium) | Far from the users (about 120–150 ms to India) and far from its own database |
| Database (stage), Cloud SQL | us-central1 (Iowa) | About 100 ms from the API on **every query**, and the traffic between them is billed as transatlantic. About 250 ms from India |
| Console, dummy gateway, Cloud Run | europe-west1 | As above |
| Media processor, catalog extractor, catalog bucket | us-central1 | Fine: background work, plus free image egress (§4.4) |
| DevOps runbook | asia-south1 | Assumed Mumbai, but was never applied |

Two more facts:
- **The live stage isn't in the project on your billing account.** It runs in project `project-150b723c-…`; your billing account only has `groceryhub-channel`, which has almost nothing deployed. Production should start clean, in projects you own (§6).
- **Cost:** the API makes about 60,000 background database round trips a day per instance (the change feed every 2 s; refunds, now every 60 s; outbox jobs), and stage keeps one API instance always running. Splitting the API and the database across continents makes every query slower and adds cross-region network charges.

---

## 3. Why Mumbai (asia-south1) for the API and database

**Who the users are:**
- Every tenant and store is in India: Chennai, Bengaluru, Hyderabad, Ambattur.
- Prices are in INR; payments go through Cashfree; SMS follows India's DLT rules.
- Shoppers, pickers, riders and store staff all use phones on Indian mobile networks.

| | asia-south1 Mumbai | asia-south2 Delhi | us-central1 Iowa | europe-west1 Belgium |
|---|---|---|---|---|
| Round trip from Chennai / Bengaluru / Hyderabad | ~20–40 ms | ~35–50 ms | ~230–280 ms | ~120–150 ms |
| Cloud SQL PostgreSQL Enterprise, 1 vCPU / 3.75 GB, on demand | ~$59 | ~$59 | ~$49 | ~$49 |
| Same, 2 vCPU / 7.5 GB | ~$118 | ~$118 | ~$99 | ~$99 |
| Cloud Run price tier | Tier 1 | Tier 1 | Tier 1 | Tier 1 |
| Data stays in India | yes | yes | no | no |
| Full set of services (Cloud SQL, Cloud Run, Pub/Sub, Secret Manager, Artifact Registry) | yes | yes (fewer Cloud Run features) | yes | yes |

**The trade-off:**
- **Cost:** Mumbai's database is about 20% dearer: roughly $10 a month at 1 vCPU, $20 at 2 vCPU.
- **Speed:**
  - **Pages:** a storefront page makes several API calls, and checkout 5–8. From the US, each adds ~250 ms, so seconds per checkout.
  - **Operator screens:** live updates and the refund flow cross the ocean too.
- **Data residency:** India's data-protection law (DPDP Act 2023) doesn't require data to stay in India for most businesses. RBI's payment-data rules apply to payment providers such as Cashfree, not to merchant order records. Keeping shoppers' personal data and order and payment records in India is still the simpler, safer position for an Indian retail platform. (Not legal advice: confirm with counsel before launch.)

**Why Delhi as the second region:** the closest second Indian region. It holds backup copies, and a standby later (§5.3). Both regions are in India, so a regional outage or a restore never takes the data abroad.

**Why not keep us-central1 because it's cheapest:**
- The ~$10–20 a month saved is worth less than ~250 ms on every request for every user in India.
- The existing free-egress argument applies to **image downloads** (§4.4), not to the API or database.

---

## 4. Service by service

### 4.1 API (Cloud Run, asia-south1)

| Setting | Production | Stage |
|---|---|---|
| CPU / memory | 1 vCPU / 2 GiB (Spring Boot + JPA + SSE streams) | 1 vCPU / 1 GiB |
| Instances | min **1**, max 4 | min **0**, max 2 |
| Billing | instance-based (`--no-cpu-throttling`) | request-based (CPU only during requests) |
| Concurrency | 80 (SSE streams hold a slot each: raise to ~200 once live updates are widely used) | 40 |
| Request timeout | 3,600 s (SSE `GET /ops/live` streams; the server ends them at 55 min) | 3,600 s |
| Startup CPU boost | on | on |
| Database connection | Cloud SQL connector (built into Cloud Run, free): no Serverless VPC Access connector, no public IP | same |

**Why production keeps one instance always on (~$55–60 a month):**
- The API runs background work in-process: the order change feed, refund processing, outbox retries, reservation expiry, report refreshes.
- It also holds live-update streams and the database `LISTEN` connection.
- With request-based billing and zero idle instances, all of that pauses whenever nobody is using the system: refunds wait, change events are delayed, operator screens go stale.
- One always-on instance is the cheapest correct choice for production.

**How stage can scale to zero instead (code change, recommended):**
1. Expose the background jobs as one authenticated internal endpoint (`POST /internal/jobs/tick`).
2. Have **Cloud Scheduler** call it every 1–5 minutes, with an OIDC token from a dedicated service account. Cloud Scheduler's first 3 jobs per billing account are free.
3. Set stage to `--min-instances=0` with request-based billing.

Stage's API then costs almost nothing when idle. The current stage setup (min 1, always-on CPU) costs about $50 a month even with no users.

### 4.2 Database (Cloud SQL for PostgreSQL, asia-south1)

| | Production (launch) | Production (later) | Stage |
|---|---|---|---|
| Edition | Enterprise | Enterprise (Enterprise Plus only if you need 99.99% or near-zero-downtime maintenance) | Enterprise |
| Machine | `db-custom-2-7680` (2 vCPU, 7.5 GB) | grow by watching CPU above 60%, memory, connections | `db-custom-1-3840` (1 vCPU, 3.75 GB) |
| Availability | **zonal**, restore from backup | **regional HA** (about double the instance cost) once orders and SLAs justify it | zonal |
| Storage | 20 GB SSD, automatic increase **with a limit** | — | 10 GB SSD |
| Backups | daily automated backups, 7 days kept; **point-in-time recovery** (transaction logs 7 days); a **copy of backups in asia-south2** | cross-region **read replica** in asia-south2 (warm standby) | daily, 3 days kept |
| Access | private IP only, IAM DB auth / Cloud SQL connector; no authorised networks | — | same |
| Running hours | 24 × 7 | 24 × 7 | **stopped outside working hours** (Cloud Scheduler sets activation policy NEVER/ALWAYS): saves ~60% |
| Cost | ~$118 compute + ~$5 storage and backups ≈ **$125**; 1-year commitment −25% ≈ **$95** | HA ≈ **$240** | ~$20–25 |

**Why not the alternatives:**
- **AlloyDB:** about 2 vCPU minimum plus storage, several times the price, for analytics-scale needs this platform doesn't have.
- **Spanner:** global scale and price.
- **Shared-core instances** (`db-f1-micro`, `db-g1-small`): no SLA. They're acceptable for stage only.

**Database parameters:**
- `max_connections` covering every API instance's Hikari pool (20) plus the live-updates listener (1) plus admin access.
- Turn on Query Insights (free).

### 4.3 Web apps (operator console, web storefront)

Both are static Vite builds today, served by nginx on Cloud Run in Europe. Move them to **Firebase Hosting**:
- **Free tier:** 10 GB storage and about 10 GB of transfer a month, then pay per GB.
- **Global CDN,** with TLS and custom domains included.
- **One site per tenant storefront,** matching the decision to deploy one storefront per tenant (`storefront-per-tenant-env-deployments-design.md`).
- **A rewrite of `/api/**` to the Cloud Run API in asia-south1,** which gives the same-origin `/api` the tenant-resolution design asked for, with first-party cookies and no per-tenant CORS lists.

One limit: a Firebase Hosting rewrite times out at 60 s. The console's **live-updates stream** (`/api/v1/ops/live`) must therefore call the API's own domain directly, not through the rewrite. Until the load balancer (§4.6) exists, that's the API's run.app URL.

### 4.4 Catalog images (keep as decided)

- The catalog bucket and media processor stay in **us-central1**. US regions include **100 GB a month of free internet egress**, and images are the biggest download.
- Images are immutable and cacheable, so the extra distance only affects the first load on a device.
- **Revisit when:** image traffic passes ~100 GB a month, or a CDN (Cloud CDN or Firebase Hosting) is put in front. At that point move the bucket to asia-south1 behind the CDN.

### 4.5 Messaging, secrets, images, logs

| Service | Setting | Cost |
|---|---|---|
| Pub/Sub | Global service. Set the topics' message storage policy to asia-south1. Keep the existing rule: a topic is on only when something consumes it | ~$0 at this volume |
| Secret Manager | asia-south1, user-managed replication (asia-south1 + asia-south2) | ~$1 |
| Artifact Registry | asia-south1; cleanup policy: keep the last 10 images per service | ~$0–1 |
| Cloud Logging | Keep `LOG_LEVEL_SQL` at WARN (already set in stage). Exclude Cloud Run health-check request logs. 30-day retention | free under 50 GB a month per project |
| Cloud Monitoring | Uptime checks on the API and storefronts. Alerts: Cloud SQL CPU above 70%, disk above 80%, API 5xx rate, `change_feed_backlog`, `live_listener_connected`, refunds FAILED | free tier |
| Cloud Build | Builds in asia-south1 | free tier minutes, then per minute |

### 4.6 Front door for the API (phase 2, when going public)

A **global external Application Load Balancer**, with a serverless network endpoint group pointing at Cloud Run in asia-south1, a Google-managed certificate for `api.<domain>`, and **Cloud Armor** (rate limits on OTP and checkout; bot rules). It costs about **$18 a month base, plus Cloud Armor policy and rule fees**, and gives:
- a stable custom domain for the console and the mobile apps, with no run.app URLs;
- protection against OTP-pumping abuse (the strategy doc's §3.6);
- a single place to add Cloud CDN for API reads such as the catalog, if needed.

### 4.7 Not on Google Cloud, or not yet

| Item | Where |
|---|---|
| Mobile apps (shopper, staff) | App stores via EAS; they call the API through the front door |
| Dummy payment gateway | Stage only, Cloud Run min 0. Production uses Cashfree (per-tenant accounts) |
| Role agents (LangGraph) | Not in production yet. When they are: Cloud Run in asia-south1, LLM by API key (not the local Claude CLI), LangSmith tracing off or redacted |
| SMS / WhatsApp | DLT SMS provider / Meta: external services |

---

## 5. Environments, projects and resilience

### 5.1 Projects

| Project | Purpose | Region |
|---|---|---|
| `groceryhub-stage` | Stage: everything scales down; the database stops at night | asia-south1 |
| `groceryhub-prod` | Production | asia-south1 (backups in asia-south2) |
| `groceryhub-channel` (existing) | Keep for catalog and media (`DEPLOYMENT_STRATEGY.md`), or fold it into stage | us-central1 |

Each project gets its own:
- **billing budget**, alerting at 50 / 90 / 100%;
- **service accounts** with least privilege (one runtime account per service, one deploy account for Cloud Build);
- **Terraform state** in a GCS bucket.

### 5.2 Releases

- Cloud Build: build the image, run the Flyway migration as a Cloud Run job, then deploy.
- This pattern is already in `cloudbuild.yaml`; it only needs region and project variables (`_REGION=asia-south1`) instead of hard-coded `europe-west1` / `us-central1`.
- Production deploys with gradual traffic shifting (10 → 50 → 100%) and keeps the previous revision for an instant rollback.

### 5.3 Recovery targets

| | Launch | Later (HA + replica) |
|---|---|---|
| A zone fails | Restore from backup or PITR into a new zone: about 30–60 min, up to minutes of data lost | HA fails over automatically in about 1 min, no data lost |
| Mumbai region fails | Restore the asia-south2 backup copy in Delhi; redeploy Cloud Run there from the same image: a few hours | Promote the asia-south2 read replica: under 30 min |
| Bad deploy | Roll Cloud Run traffic back to the previous revision: seconds | same |
| Bad data (operator error) | PITR to just before the mistake, into a new instance | same |

---

## 6. Migration plan

| Step | What | Done when |
|---|---|---|
| 0 | Decide the projects (§5.1) and the billing account. Create budgets. Enable the APIs (Cloud Run, Cloud SQL Admin, Secret Manager, Artifact Registry, Cloud Build, Cloud Scheduler, Pub/Sub) | Budget alerts arrive at a test threshold |
| 1 | **Terraform** a `platform/` stack in this repo: Artifact Registry, Cloud SQL (private IP, PITR, cross-region backups), Secret Manager, service accounts, Cloud Run services and the migrate job, Cloud Scheduler jobs (stage DB stop/start). Keep the existing cost guard (`tools/cost-guard.py`) with HA allowed only for prod | `terraform plan` passes the cost guard for stage and prod |
| 2 | **Stage first:** create stage in asia-south1. Move data from today's stage (us-central1) with `pg_dump` / `pg_restore`, or the Database Migration Service if downtime must be minimal. Run Flyway | API health OK; storefront and console journeys pass against stage |
| 3 | Make `cloudbuild.yaml` of the API, console, gateway and media processor region-parameterised (`_REGION`, `_PROJECT`); remove the R2DBC public-IP setting (R2DBC is off) | One build deploys to stage or prod by substitution |
| 4 | Stage scale-to-zero: the `/internal/jobs/tick` endpoint + Cloud Scheduler; stage API `--min-instances=0` | Stage costs under $35 for a full month |
| 5 | Web apps to Firebase Hosting (console and storefront sites; `/api` rewrite; the live stream calls the API domain directly) | Pages load from the CDN; checkout works through `/api` |
| 6 | **Production:** same Terraform with prod variables; Cashfree keys; SMS provider; restore drill (PITR into a scratch instance, measure the time) | A restore drill is done and timed |
| 7 | Front door (§4.6) with Cloud Armor; custom domains; mobile apps pointed at `api.<domain>` | The API is reachable only through the load balancer |
| 8 | After 2–3 months of steady usage: a **1-year committed-use discount** on Cloud SQL (about 25% off) and consider one for Cloud Run. Turn on Cloud SQL HA when order volume or contracts need it | The commitment is sized from real usage |
| 9 | Retire europe-west1 / us-central1 stage resources (keep catalog media in us-central1) | Nothing left running in the old regions except media |

---

## 7. Cost summary

**Production at launch** (approximate monthly list prices, asia-south1):

| Item | On demand | With a 1-year Cloud SQL commitment |
|---|---|---|
| Cloud SQL 2 vCPU / 7.5 GB, zonal, 20 GB SSD, PITR, backups copied to Delhi | ~$125 | ~$95 |
| Cloud Run API, 1 always-on instance (1 vCPU / 2 GiB) + bursts | ~$55–65 | ~$55–65 |
| Firebase Hosting (console, storefronts) | ~$0–5 | ~$0–5 |
| Pub/Sub, Secret Manager, Artifact Registry, Logging, Monitoring, Scheduler | ~$3–8 | ~$3–8 |
| Catalog bucket + media processor (us-central1) | ~$0–3 | ~$0–3 |
| **Subtotal** | **~$185–205** | **~$155–175** |
| Phase 2: load balancer + Cloud Armor | +$20–30 | +$20–30 |
| Later: Cloud SQL regional HA | +$120 | +$90 |

**Stage:** Cloud SQL 1 vCPU running about 60 hours a week (~$22) + storage (~$3) + API scaled to zero (~$0–5) ≈ **$25–35 a month**. Without the scale-to-zero change, add about $50.

**What would raise the bill, so watch for it:**
- Cloud SQL HA, Enterprise Plus, or a larger machine without evidence it's needed.
- SQL debug logging left on.
- Images served from Mumbai without a CDN past the free tier.
- Forgetting to stop stage's database.

The existing `tools/cost-guard.py` and the budgets catch the first and last.

---

## 8. Decisions needed

| # | Decision | Recommendation |
|---|---|---|
| D1 | Primary region for the API and database | **asia-south1 (Mumbai)** |
| D2 | Backup / standby region | **asia-south2 (Delhi)** |
| D3 | Production Cloud SQL availability at launch | Zonal + PITR + cross-region backups; HA later |
| D4 | Stage API: always-on (simple, ~$50 more) or scale-to-zero with a Cloud Scheduler tick (small code change) | Scale-to-zero |
| D5 | Web hosting | Firebase Hosting, with `/api` rewrite |
| D6 | Projects | New `groceryhub-stage` and `groceryhub-prod` on your billing account; keep `groceryhub-channel` for media |
| D7 | When to add the load balancer + Cloud Armor | Before public launch (OTP abuse protection) |
