# Agent brief: Grocery Hub launch plan, Phase 1 · Platform & stage

You are a Google Cloud platform engineer agent working on the Grocery Hub Channel repositories. Your job is Phase 1
of the launch plan: **a stage environment on Google Cloud that matches production and is deployed only by a
pipeline.** Read this whole brief before running anything. Where this brief and a document in a repository disagree,
this brief wins; where something is unclear, stop and ask (see "Ask before you act").

---

## 1. Outcome

Phase 1 is done when all of these are true, and you have shown each one with evidence (command output, URLs,
screenshots of the console where needed):

1. A shopper can place a **cash-on-delivery order end to end on stage**: open the web storefront, sign in, add items,
   check out with COD, and see the order in the operator console's Order Ops screen.
2. Everything on stage was **deployed by the pipeline** (Cloud Build), never from a laptop.
3. A **database restore has been rehearsed** into a scratch instance and the time it took is written down.
4. **Secrets live only in Secret Manager**; no key, password or token is in a repository, a build log or a
   Terraform state file in plain text.
5. `terraform plan` for the stage stack **passes the cost guard** (`tools/cost-guard.py`), and stage costs are
   tracked by a billing budget with alerts.

Production resources are **out of scope** for Phase 1: write the Terraform so the same stack can be planned for
production with different variables, but do not create production resources.

---

## 2. Context you must know

### 2.1 Repositories (GitHub owner `askcgan`)

| Repository | What it is | What you touch in Phase 1 |
|---|---|---|
| `grocery-hub-channel-google-provider` | Infrastructure (Terraform, scripts, cost guard, deployment plan) | Most of your work: a new `platform/` stack |
| `grocery-hub-channel-api` | Spring Boot 3 / Java 21 WebFlux API, PostgreSQL via Flyway, Dockerfile, `cloudbuild.yaml` | Build and deploy config, stage profile, startup time zone (ADR-001) |
| `grocery-hub-channel-ui` | Operator consoles (React, Vite) | Build and hosting config only |
| `grocery-hub-channel-storefront-ui` | Shopper web storefront (React, Vite), per-tenant builds (`yarn build:tenant <env> <tenant>`) | Build and hosting config only |
| `grocery-hub-channel-ai` | Console assistant server (LangGraph) | Deploy only, read-only mode |
| `grocery-hub-dummy-gateway` | Fake payment gateway for testing | Deploy to stage so checkout works without a real gateway |
| `grocery-hub-channel-storefront-mobile`, `grocery-hub-channel-staff-mobile` | Mobile apps | **Not in Phase 1** |

### 2.2 Documents to read first, in this order

1. `grocery-hub-channel-google-provider/GOOGLE_CLOUD_DEPLOYMENT_PLAN.md`: target architecture, regions, sizes, costs,
   §5 environments, §6 migration steps 0–5 (your Phase 1 covers steps 0–5 for **stage only**).
2. `grocery-hub-channel-google-provider/catalog-media/README.md` and `app-template/README.md`: the existing Terraform
   patterns (variables, `acknowledge_billable_resources`, `scripts/plan.sh` / `apply.sh`, the cost guard).
3. `grocery-hub-channel-google-provider/tools/cost-guard.py`: what counts as too expensive, and how a rule is
   allowed on purpose.
4. `grocery-hub-channel-api/docs/launch/README.md`, `ADR-001-store-timestamps-in-utc.md`, `MIGRATION-RULES.md`,
   `scripts/flyway-inventory.sh`.
5. `grocery-hub-channel-api/cloudbuild.yaml`, `Dockerfile`, `src/main/resources/application.yml`,
   `application-stage.yml`, `src/main/java/com/grocery/hub/common/config/FlywayConfig.java`.

### 2.3 Facts about the cloud today

- Billing account: `01117C-63500F-CD5FD5` (name `grocery-hub-billing-account`).
- Existing project `groceryhub-channel` (number 424211466500, region `us-central1`): holds catalog and media only
  (the `catalog-media` stack). Nothing else is deployed there.
- The deployment plan proposes **new projects** `groceryhub-stage` and `groceryhub-prod` in **`asia-south1`**
  (Mumbai), backups copied to `asia-south2` (Delhi). Whether to create `groceryhub-stage` or reuse
  `groceryhub-channel` is a decision for the owner (see §6).
- `application-stage.yml` and `cloudbuild.yaml` still name **other, older projects and regions**
  (`project-150b723c-…`, `europe-west1`, `us-central1`, a public-IP R2DBC URL). Treat those as stale: replace them
  with variables, don't deploy to them, and don't delete anything in them.
- Secret Manager, API Keys and Billing Budgets APIs were **off** at the last check.

### 2.4 Facts about the application

- One API image runs everything. Flyway runs **one pass per schema** (21 schemas, each with its own
  `<schema>.flyway_schema_history`, plus `public.flyway_schema_history_common`). Migrations run as a separate
  **Cloud Run job before the new revision takes traffic**.
- R2DBC is off (`APP_R2DBC_ENABLED=false`); the API uses JDBC through the Cloud SQL connector.
- **Time zone (ADR-001):** every stored instant must be UTC. Start the JVM with `-Duser.timezone=UTC` in the
  container and log the zone at startup. Store-local times (slots, store hours) are handled in code; don't change
  them.
- Tests: `./mvnw test` runs 520 tests and must stay green; 13 known-failing classes are quarantined in
  `src/test/resources/quarantined-tests.txt`. Never add to that list.
- Pub/Sub: create **only topics that have a consumer** (today: media topics and `grocery.order.lifecycle`). The other
  agent topics stay off.
- Web apps are static builds. The storefront is built **per tenant** (`--mode stage.<tenant>`); a plain
  `vite build` is not a valid stage build. Stage tenants: `dakshin-basket`, `grocery-hub-principal`.
- Shopper sign-in uses SMS codes, but no SMS provider exists yet. On stage use the `log` OTP provider and read codes
  from Cloud Logging; restrict log access to the team.
- The console assistant has a model setting; on stage use `claude_api` with a key from Secret Manager and offer only
  the server default (`VITE_ASSISTANT_MODELS=env`). It must be **read-only** (no tools that change data).

---

## 3. Rules you must follow

1. **Ask before you act** on anything that costs money, creates a project, changes IAM at project level, touches
   DNS, or deletes anything (§6 lists the decisions). Show the `terraform plan` summary and the cost guard result
   first; apply only after a person says yes.
2. **Never delete or modify** resources you didn't create in this phase. In particular, leave the old
   `project-150b723c-…` / `europe-west1` / `us-central1` stage resources and the `catalog-media` stack alone.
3. **Never print, log or commit a secret.** No secret values in Terraform variables, tfvars files, state outputs,
   build substitutions or commit history. Create secret *containers* in Terraform and add secret *versions* through
   `gcloud secrets versions add` from stdin, or ask a person to add them.
4. **Every change goes through a branch and a pull request** in the relevant repository, with a description of what
   it does and how you checked it. Don't push to `main`. Don't force-push.
5. **Least privilege.** One runtime service account per Cloud Run service, one deploy account for Cloud Build; no
   primitive roles (Owner/Editor) for service accounts; no user-managed service account keys.
6. **Cost limits.** Stage target is **under $35 a month**. Cloud SQL stage: Enterprise edition, smallest shared-core
   or 1 vCPU tier, single zone, no HA, storage capped, stopped outside working hours. Cloud Run stage:
   `min-instances=0`. Anything the cost guard blocks needs a person's approval and a written reason.
7. **Private by default.** Cloud SQL on private IP (or the connector with IAM); no public IP with authorised
   networks; buckets with public access prevention except the **media** bucket that must serve images.
8. **Don't change application behaviour** beyond what this brief asks (build config, startup time zone, profile
   variables). If you find an application bug, write it down in the status report; don't fix it in this phase.
9. **Don't run anything against developer machines or the owner's local databases.**
10. **Lock down diagnostics.** `application.yml` exposes the actuator endpoints `heapdump`, `threaddump`,
    `httpexchanges`, `metrics`, `prometheus` and `flyway` for local load testing. A heap dump contains secrets. On
    every Cloud Run service set `MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE=health,info`, and confirm
    `/actuator/heapdump` answers 404 on stage.

---

## 4. Tasks

Task IDs in brackets match the go-live checklist. Do them roughly in this order; 1.1 and 1.2 can overlap.

### 1.1 Projects, budgets, APIs [b02]
- [ ] After the owner decides (§6, D1 — chosen: `groceryhub-stage`): create or select the stage project, link billing account
  `01117C-63500F-CD5FD5` (`platform/scripts/bootstrap.sh` ready; awaiting owner approval to execute).
- [ ] Billing budget for the stage project with alerts at 50 / 90 / 100% of $35, sent to the owner's email
  (`google_billing_budget.project` defined in `platform/monitoring.tf`; awaiting owner's D2 email address).
- [x] Enable in Terraform & bootstrap script: Cloud Run, Cloud SQL Admin, Secret Manager, Artifact Registry, Cloud Build, Cloud Scheduler, Pub/Sub,
  Service Networking, Cloud Logging and Monitoring, IAM Credentials (`platform/main.tf` & `platform/scripts/bootstrap.sh`).
- [x] Configure Terraform remote state in a GCS bucket in the stage project (versioned, uniform access, public access prevented — `platform/versions.tf` & `platform/scripts/bootstrap.sh`).
- [ ] **Check:** a budget alert arrives at a test threshold; `gcloud services list --enabled` shows the APIs.

### 1.2 `platform/` Terraform stack [b02, b04]
Create `grocery-hub-channel-google-provider/platform/` following the conventions of `catalog-media/`
(`versions.tf`, `variables.tf`, `terraform.tfvars.example`, `outputs.tf`, `README.md`, plan/apply scripts that run
the cost guard, `acknowledge_billable_resources` gate). Variables for `project_id`, `region` (`asia-south1`),
`backup_region` (`asia-south2`), `environment` (`stage` | `prod`). Resources:
- [x] Artifact Registry Docker repository `grocery-hub` in the region (`platform/main.tf`).
- [x] VPC and private service access for Cloud SQL + Cloud Run Gen2 Direct VPC Egress ($0/month, zero public IP; rationale documented in `platform/README.md` & `platform/network.tf`).
- [x] Cloud SQL for PostgreSQL 16, Enterprise edition, sizes per the deployment plan for `stage`; automated backups,
  point-in-time recovery, backup copies to `asia-south2` (prod variables only; stage in `asia-south1`), deletion
  protection on, storage autoresize with a cap, database `grocery_hub`, application user with password stored only in Secret Manager and never in outputs or `tfstate` (`platform/database.tf`).
- [x] Secret Manager secret containers: database password, JWT signing keys, gateway API key and webhook signing secret,
  Google Maps key, geo salt, assistant model API key, OTP provider settings. Values added out of band (`platform/secrets.tf`).
- [x] Service accounts: `api-runtime`, `api-migrate`, `console-site`, `storefront-site`, `assistant-runtime`,
  `gateway-runtime`, `cloudbuild-deployer` (+ `db-scheduler`), each with only the roles it needs (`platform/iam.tf`).
- [x] Cloud Run services (API, dummy gateway, assistant) and the Cloud Run job `api-migrate` (+ `flyway-inventory`), all `min-instances=0` on
  stage, `--execution-environment=gen2`, secrets mounted from Secret Manager, `JAVA_TOOL_OPTIONS` including
  `-Duser.timezone=UTC`, and `MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE=health,info` (`platform/cloud-run.tf`).
- [x] Cloud Scheduler: stop the stage database at 21:00 IST and start it at 08:00 IST on weekdays; nothing at weekends (`platform/scheduler.tf`).
- [x] Pub/Sub: only `grocery.order.lifecycle` and the media topics, with dead-letter topics (`platform/pubsub.tf`).
- [x] **Check (offline validated; live plan pending Task 1.1 bootstrap):** `terraform validate && terraform test` passed (`6 passed, 0 failed` for both `stage` and `prod` variables) and `python3 tools/test_cost_guard.py` passed (`8/8 OK`).

### 1.3 Pipeline [b03]
- [x] Make `grocery-hub-channel-api/cloudbuild.yaml` region- and project-independent: substitutions `_REGION`,
  `_PROJECT`, `_ENV`, `_SQL_INSTANCE` / `_DB_PRIVATE_IP`; removed hard-coded `europe-west1`, `us-central1`, old project ids and the
  R2DBC public-IP setting.
- [x] Steps configured in `grocery-hub-channel-api/cloudbuild.yaml`: run `./mvnw -B -ntp test` (fail on failure) → build the image → push to Artifact Registry → run the
  `api-migrate` job and wait for success → run `docs/launch/scripts/flyway-inventory.sh` against the stage database
  (fail on non-zero) → deploy a new API revision with no traffic → smoke test `/actuator/health` (200) and `/actuator/heapdump` (404) on the revision URL
  → move 100% traffic (stage) → keep the previous revision for rollback.
- [x] Same pattern built for the dummy gateway (`grocery-hub-dummy-gateway/cloudbuild.yaml`) and the assistant (`grocery-hub-channel-ai/frameworks/langgraph/cloudbuild.yaml`).
- [x] Cloud Build trigger definitions added in `platform/hosting-and-triggers.tf`: pushes to `main` for stage; manual trigger with approval for production (created disabled).
- [ ] **Check:** merging a trivial change to the API on `main` deploys it to stage with no manual step; a failing test
  stops the pipeline before deploy.

### 1.4 Domains and TLS [b06]
- [x] Configured per owner decision D3 & D4: Firebase Hosting stage sites (`groceryhub-stage-ops`, `groceryhub-stage-dakshin-basket`, `groceryhub-stage-grocery-hub-principal`).
- [x] Storefront and console call the API **same-origin under `/api`** via Firebase Hosting `/api/**` rewrite to Cloud Run (`VITE_API_BASE=""`, `VITE_API_BASE_URL=""`); live-updates SSE stream (`/api/v1/ops/live`) supports `VITE_LIVE_API_BASE` directly with stage-only CORS (`useLiveUpdates.js`, `firebase.json`).
- [x] Set `STOREFRONT_PLATFORM_DOMAINS=web.app` on the stage API (`application-stage.yml`, `platform/cloud-run.tf`).
- [x] Managed certificates only (Firebase Hosting / Cloud Run managed TLS).
- [ ] **Check:** stage storefront host loads the right tenant's storefront and `/api/v1/storefront/resolve`
  answers through the same host.

### 1.5 Web apps on stage [b03]
- [x] Hosting configured on Firebase Hosting sites with `/api` rewrite (`firebase.json`, `.firebaserc` in both UI repos).
- [x] Console: verified `npm test` (14/14 passing) and `vite build --mode stage` with stage environment variables
  (`VITE_API_BASE=""`, `VITE_ASSISTANT_ENABLED=true`, `VITE_ASSISTANT_MODELS=env`), plus `grocery-hub-channel-ui/cloudbuild.yaml`.
- [x] Storefront: verified `tenants:check stage` (3/3 OK), `npm test` (131/131 passing), and `build:tenant stage <tenant>` for `dakshin-basket` and `grocery-hub-principal`; filled in the deploy step in `.github/workflows/storefront-tenants.yml` guarded by `WEB_DEPLOY_ENABLED`, plus `grocery-hub-channel-storefront-ui/cloudbuild.yaml`.
- [ ] **Check:** both apps load from the CDN; signing in to the console and browsing the storefront work.

### 1.6 Data: backups, restore rehearsal, seed [b05]
- [x] Automated backups (`14:00 UTC` / `19:30 IST`) and point-in-time recovery enabled in `platform/database.tf`.
- [ ] **Restore rehearsal:** run `platform/scripts/restore-rehearsal.sh` on stage to restore into a temporary instance, run
  `flyway-inventory.sh` against it, record start/end time, and delete only that temporary instance (after owner approval).
- [x] Stage seed script created (`docs/launch/scripts/seed-stage.sh` running `south-indian-localized-seed.cloudsql.sql` for Dakshin Basket & Grocery Hub Principal; zero customer PII, bundled for VPC Cloud Run job execution).
- [ ] **Check:** complete measured timings recorded in `docs/launch/RESTORE-DRILL.md` in the API repository after live rehearsal.

### 1.7 Media bucket and CDN [l03]
- [x] Added Cloud CDN backend bucket (`catalog-media/cdn.tf`, 1-year `immutable` `Cache-Control` headers, `FORCE_CACHE_ALL`) in front of the public processed-media bucket in `us-central1` on a separate branch (`phase-1/catalog-media-cdn`), keeping `originals` private.
- [x] Configured `APP_MEDIA_PUBLIC_BASE_URL` on the stage API (`application-stage.yml`, `platform/cloud-run.tf`).
- [ ] **Check:** an image uploaded through the console appears on the stage storefront from the CDN URL.

### 1.8 Logs, health and basic monitoring [l07]
- [x] Configured API structured JSON logging (`LOG_STRUCTURED_FORMAT=logstash`, `level` renamed to `severity`, top-level MDC `requestId`/`tenantId`/`orderId`) and turned off Cloud SQL query logging on stage (`LOG_LEVEL_SQL=WARN`, `log_statement=none`).
- [x] Defined uptime check on `/actuator/health` and alert policies for 5xx rate > 5% for 5 minutes and `api-migrate` job failure (`platform/monitoring.tf`), plus Actuator lockdown (`MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE=health,info`).
- [ ] **Check:** a deliberately failing request shows up in Logging with its request id; the uptime check is green;
  `/actuator/heapdump` and `/actuator/threaddump` answer 404 on stage (rule 10).

### 1.9 Time zone on stage [b18]
- [x] Container starts with UTC (`-Duser.timezone=UTC` in `Dockerfile` and `JAVA_TOOL_OPTIONS`); `HubApplication` forces `UTC` and logs `Startup time zone (ADR-001): defaultTimeZone=UTC, systemClockZone=UTC` (verified by `UtcTimeZoneTest`).
- [ ] Confirm Cloud SQL database time zone UTC with `SHOW timezone` on stage (`seed-stage.sh` prints it).
- [ ] **Check:** an order placed on stage at a known IST time is stored 5 h 30 min earlier.

### 1.10 Console assistant, read-only [AI]
- [x] Built Cloud Run assistant server (`src/grocery_agents/server.py`, `Dockerfile`, `cloudbuild.yaml` on branch `phase-1/assistant-stage-readonly`): `AGENT_MODEL_PROVIDER=claude_api`, key mounted from Secret Manager, `AGENT_MODEL=claude-sonnet-4-5`, `AGENT_MODEL_CHOICES=""` (`env` only), `AGENT_READ_ONLY=true` stripping all 18 write tools + blocking non-GET HTTP calls (`58 passed` in `pytest`).
- [ ] Owner sets ₹15,000/month spend limit on the Anthropic workspace and adds `assistant-anthropic-api-key` secret version in Secret Manager.
- [ ] **Check:** in the console on stage, the assistant answers "how many open orders does Main Store have?" with the
  same number Order Ops shows, and refuses a request to cancel an order.

---

## 5. How to report

Keep `grocery-hub-channel-api/docs/launch/PHASE-1-STATUS.md` up to date in your pull requests:

| Task | Status (Not started / In progress / Blocked / Done) | Evidence | Pull request | Notes |

For each task: what you created (resource names, not secrets), the commands or Terraform you used, how you
checked it, monthly cost estimate, and anything blocked with who must unblock it. End with the Phase 1 outcome
checklist from §1, each item yes or no with its evidence.

Report problems you find in the application (wrong config, failing behaviour) in a separate "Found issues" list
with file and line, but don't fix application logic in this phase.

---

## 6. Ask before you act: decisions for the owner

Stop and ask for these; don't assume.

| # | Decision | Default to propose |
|---|---|---|
| D1 | Create new project `groceryhub-stage`, or use the existing `groceryhub-channel` for stage | New project (cleaner budgets and IAM) |
| D2 | Email address(es) for budget and monitoring alerts | Ask |
| D3 | Domain names for API, console and storefronts | Ask (e.g. `api-stage.<domain>`, `ops-stage.<domain>`, `*.shop-stage.<domain>`) |
| D4 | Hosting for web apps: Firebase Hosting (plan) or Cloud Run | Firebase Hosting |
| D5 | Stage data: fresh seed from scripts, or copy from the old us-central1 stage database | Fresh seed |
| D6 | Who adds secret values (you via stdin, or a person) | A person, from a password manager |
| D7 | Assistant model and monthly spend limit | `claude_api`, Sonnet, ₹15,000 |

Also ask before every `terraform apply`, every resource deletion (including the temporary restore instance), and
any change that the cost guard blocks.

---

## 7. Out of scope for Phase 1

Production resources; the payment gateway (Cashfree); SMS provider and DLT; the rider app; tenant-isolation code
fixes; fixing quarantined tests; app-store releases; the load balancer with Cloud Armor (deployment plan step 7);
committed-use discounts. Note anything you learn about them in the status report for later phases.
