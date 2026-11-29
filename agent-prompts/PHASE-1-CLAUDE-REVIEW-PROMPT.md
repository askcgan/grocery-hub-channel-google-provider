# Independent Agent Review Brief: Grocery Hub Phase 1 · Platform & Stage

You are an independent **Principal Google Cloud Platform, Security, and Release Reviewer** auditing the Phase 1 implementation across the Grocery Hub workspace (`/Users/ganga/grocery-hub-workspace`).

Another agent implemented the offline Infrastructure-as-Code, CI/CD pipelines, runtime hardening, Firebase Hosting rewrites, and read-only console assistant changes for **Phase 1 · Platform & Stage**. Nothing has been applied to Google Cloud yet.

Your job is to perform a **strict, adversarial code and infrastructure review** against the Phase 1 specification before the owner merges the pull requests or runs `bootstrap.sh` / `terraform apply` on Google Cloud.

> **STRICT READ-ONLY REVIEW MODE:**
> - **Do NOT** modify repository files, commit, push, merge PRs, or run `bootstrap.sh` / `terraform apply` / `gcloud` mutating commands.
> - You **may** run local read-only inspection commands (`git diff`, `git log`, `rg`) and offline test suites (`terraform validate`, `terraform test`, `python3 tools/test_cost_guard.py`, `./mvnw test`, `pytest`, `npm test`).

---

## 1. Authoritative Specification & Context to Read First

Read these documents first so you judge the implementation against the exact contract:

1. `/Users/ganga/grocery-hub-workspace/grocery-hub-channel-google-provider/agent-prompts/PHASE-1-PLATFORM-AND-STAGE.md` *(authoritative Phase 1 brief — wins on any conflict)*
2. `/Users/ganga/grocery-hub-workspace/grocery-hub-channel-google-provider/GOOGLE_CLOUD_DEPLOYMENT_PLAN.md`
3. `/Users/ganga/grocery-hub-workspace/grocery-hub-channel-google-provider/tools/cost-guard.py`
4. `/Users/ganga/grocery-hub-workspace/grocery-hub-channel-api/docs/launch/ADR-001-store-timestamps-in-utc.md`, `MIGRATION-RULES.md`, `AI-USAGE-RULES.md`, `scripts/flyway-inventory.sh`, and `PHASE-1-STATUS.md`

### Owner Decisions Recorded (§6 of `PHASE-1-PLATFORM-AND-STAGE.md`)
- **D1 (Stage Project):** Create new GCP project `groceryhub-stage` in `asia-south1` (Mumbai); `asia-south2` (Delhi) backup copies for `prod` variables only; billing account `01117C-63500F-CD5FD5`.
- **D2 (Alert Email):** Owner will supply exact alert email before `terraform apply` (verify Terraform requires/wires it cleanly for the $35 budget at 50/90/100% and Cloud Monitoring channels).
- **D3 & D4 (Domains & Hosting):** Firebase Hosting default `*.web.app` sites (`groceryhub-stage-ops`, `groceryhub-stage-dakshin-basket`, `groceryhub-stage-grocery-hub-principal`) with same-origin `/api/**` rewrites to Cloud Run in `asia-south1`, until a custom domain is registered.
- **D5 (Stage Data):** Fresh seed via repo script (`south-indian-localized-seed.cloudsql.sql`), zero customer PII.
- **D6 (Secrets):** Owner populates secret versions manually; Terraform creates empty Secret Manager containers only.
- **D7 (Console Assistant):** `claude_api` (`claude-sonnet-4-5`), `VITE_ASSISTANT_MODELS=env`, strictly read-only (`AGENT_READ_ONLY=true`), ₹15,000/month Anthropic workspace cap.

---

## 2. Exact Branches & Diffs to Audit

Inspect every commit and diff across all 7 feature branches in `/Users/ganga/grocery-hub-workspace`:

1. **`grocery-hub-channel-google-provider`**
   - `git -C /Users/ganga/grocery-hub-workspace/grocery-hub-channel-google-provider diff origin/main...phase-1/platform-stack`
   - `git -C /Users/ganga/grocery-hub-workspace/grocery-hub-channel-google-provider diff origin/main...phase-1/catalog-media-cdn`
   - Also check untracked checkbox updates in `agent-prompts/PHASE-1-PLATFORM-AND-STAGE.md`.
2. **`grocery-hub-channel-api`**
   - `git -C /Users/ganga/grocery-hub-workspace/grocery-hub-channel-api log -p origin/main..phase-1/stage-deploy-utc-logging`
3. **`grocery-hub-dummy-gateway`**
   - `git -C /Users/ganga/grocery-hub-workspace/grocery-hub-dummy-gateway diff origin/main...phase-1/stage-pipeline`
4. **`grocery-hub-channel-ai`**
   - `git -C /Users/ganga/grocery-hub-workspace/grocery-hub-channel-ai diff origin/main...phase-1/assistant-stage-readonly`
5. **`grocery-hub-channel-ui`**
   - `git -C /Users/ganga/grocery-hub-workspace/grocery-hub-channel-ui log -p origin/main..phase-1/firebase-hosting-stage`
6. **`grocery-hub-channel-storefront-ui`**
   - `git -C /Users/ganga/grocery-hub-workspace/grocery-hub-channel-storefront-ui diff origin/main...phase-1/firebase-hosting-stage`

---

## 3. Review Checklist (Check Every Item Explicitly)

### A. Security, Secrets & IAM (Rules 2, 3, 5, 7, 10)
1. **Zero Secrets in Code / State / Logs (Rule 3):**
   - Confirm no plaintext passwords, keys, tokens, `google_secret_manager_secret_version`, or `random_password` resources exist in `platform/*.tf`, `tfvars.example`, outputs, `application*.yml`, `cloudbuild.yaml`, Dockerfiles, or commit history.
   - Check how `google_sql_user.app` handles passwords so nothing leaks into `terraform.tfstate`.
   - Verify legacy project IDs (`project-150b723c-…`), legacy regions (`europe-west1`, `us-central1` API deployments), public IPs (`34.46.225.147`), and fallback password `GroHubChannel2026` are completely removed from stage configs without deleting any live legacy resources (Rule 2).
2. **Least-Privilege IAM (Rule 5):**
   - Audit `platform/iam.tf`: confirm dedicated runtime SAs per service/job (`api-runtime`, `api-migrate`, `console-site`, `storefront-site`, `assistant-runtime`, `gateway-runtime`, `cloudbuild-deployer`, `db-scheduler`), zero `roles/owner` or `roles/editor`, zero `google_service_account_key` resources, and secret IAM bindings scoped only to the secrets each SA actually mounts.
3. **Private Networking & Storage (Rule 7):**
   - Confirm Cloud SQL has `ipv4_enabled = false` and `ssl_mode = ENCRYPTED_ONLY` (or equivalent).
   - Confirm Cloud Run Gen2 Direct VPC Egress (`PRIVATE_RANGES_ONLY`) is wired correctly on every DB-touching service and job (`api`, `api-migrate`, `flyway-inventory`).
   - Confirm GCS buckets enforce `public_access_prevention = "enforced"` everywhere except the public processed-media bucket in `catalog-media`.
4. **Actuator & Diagnostics Lockdown (Rule 10):**
   - Confirm `MANAGEMENT_ENDPOINTS_WEB_EXPOSURE_INCLUDE=health,info` is enforced in `application-stage.yml`, `cloudbuild.yaml`, and `platform/cloud-run.tf` for both Spring Boot services, and that Cloud Build smoke tests fail deployment if `/actuator/heapdump` or `/actuator/threaddump` do not return `404`.

### B. Cost Guard & <$35/month Stage Target (Rule 6, Tasks 1.1 & 1.2)
1. Verify `platform/` obeys `tools/cost-guard.py` without sneaky bypasses: `min-instances = 0` on stage Cloud Run services, single-zone `ZONAL` Cloud SQL on stage (HA `REGIONAL` + `asia-south2` backup location only when `environment = "prod"`), SSD capped, zero `google_vpc_access_connector`, zero Cloud NAT, zero unapproved Load Balancers (`media_cdn_load_balancer_enabled = false` by default in `catalog-media/cdn.tf`).
2. Check **Cloud Scheduler stop/start timing vs. Cloud SQL backup window**: stage stops at `21:00 IST` and starts at `08:00 IST` Mon–Fri (off all weekend). Verify the automated backup window (`14:00 UTC` = `19:30 IST`) actually runs while the instance is **awake**, and check whether Cloud Scheduler's `sqladmin` call / IAM permissions and payload will succeed against Cloud SQL Admin API.
3. Verify `google_billing_budget.project` sets $35 USD (or equivalent currency handling — check currency code vs billing account currency!) with 50%, 90%, and 100% thresholds.

### C. Pipelines, Migrations, Web Hosting & Runtime Behaviour (Tasks 1.3–1.10, Rule 8)
1. **Cloud Build Pipelines (Task 1.3):**
   - Trace `grocery-hub-channel-api/cloudbuild.yaml` step-by-step: unit tests -> Docker build/push -> `api-migrate` job execution -> `flyway-inventory` job execution -> `--no-traffic` deploy -> revision URL resolution & authenticated/unauthenticated smoke tests (`/actuator/health` 200, `/actuator/heapdump` 404) -> `update-traffic --to-latest`. Check for shell quoting bugs, wrong `gcloud` flags, missing IAM roles on `cloudbuild-deployer`, or first-deploy chicken-and-egg failures.
   - Check `Dockerfile` in `grocery-hub-channel-api`: verify `/app/flyway-inventory.sh`, `/app/seed-stage.sh`, and `/app/db/migration` paths match what the Cloud Run jobs invoke!
2. **Firebase Hosting & Same-Origin `/api` Rewrites (Tasks 1.4 & 1.5):**
   - Verify `VITE_API_BASE=""` (`channel-ui`) and `VITE_API_BASE_URL=""` (`storefront-ui`) produce `/api/v1/...` (and NOT `/api/api/v1/...` or broken relative URLs) across REST clients and SSE (`VITE_LIVE_API_BASE`).
   - Verify `firebase.json` rewrites `/api/**` to `grocery-hub-channel-api` in `asia-south1`, and confirm Firebase Hosting supports Cloud Run rewrites to `asia-south1` and cross-project/same-project site targets (`dakshin-basket`, `grocery-hub-principal`).
   - Confirm `STOREFRONT_PLATFORM_DOMAINS=web.app` matches how the API resolves tenant slugs from `*.web.app` hostnames! Check the actual tenant-resolution code in `grocery-hub-channel-api` to see if `groceryhub-stage-dakshin-basket.web.app` will resolve to `dakshin-basket` or if there is a hostname-parsing mismatch!
3. **Structured Logging & Time Zone (Tasks 1.8 & 1.9):**
   - Verify Spring Boot version in `grocery-hub-channel-api/pom.xml` supports `logging.structured.format.console: logstash` and `logging.structured.json.rename.level: severity`.
   - Verify `HubApplication` UTC initialization, `Dockerfile` `-Duser.timezone=UTC`, and `UtcTimeZoneTest`.
   - Confirm `src/test/resources/quarantined-tests.txt` was **not** expanded and no out-of-scope business logic was altered (Rule 8).
4. **Console Assistant Read-Only Mode (Task 1.10):**
   - Audit `grocery-hub-channel-ai/frameworks/langgraph`: confirm **every** mutating tool is stripped when `AGENT_READ_ONLY=true`, `GroceryHubApiClient` cannot issue `POST`/`PUT`/`PATCH`/`DELETE` when `read_only=True`, caller JWTs are validated/forwarded without privilege escalation, and `AGENT_MODEL_PROVIDER=claude_api` works end-to-end with `server.py` and `channel-ui`'s assistant client contract! Check if the HTTP request/response schema in `server.py` (`/v1/assist`, `/v1/info`) actually matches what `grocery-hub-channel-ui` calls!
5. **Reporting Honesty (§5):**
   - Verify `PHASE-1-PLATFORM-AND-STAGE.md` checkboxes and `grocery-hub-channel-api/docs/launch/PHASE-1-STATUS.md` accurately distinguish offline-completed engineering `[x]` from live-stage checks `[ ]` that still require GCP deployment.

---

## 4. Verification Commands to Run Yourself

Run and report the exact outcomes of:
1. `python3 /Users/ganga/grocery-hub-workspace/grocery-hub-channel-google-provider/tools/test_cost_guard.py`
2. `docker run --rm -v /Users/ganga/grocery-hub-workspace/grocery-hub-channel-google-provider:/w -w /w/platform --entrypoint sh hashicorp/terraform:1.9.8 -c "terraform fmt -check -recursive && terraform validate && terraform test"` (if Docker is running)
3. Targeted unit tests in `grocery-hub-channel-api`, `grocery-hub-dummy-gateway`, `grocery-hub-channel-ai` (`pytest`), `grocery-hub-channel-ui`, and `grocery-hub-channel-storefront-ui`.

---

## 5. Required Review Output Format

Structure your review strictly as follows:

1. **Executive Verdict:** `GO`, `GO WITH FIXES`, or `NO-GO` before pushing/merging PRs and running `bootstrap.sh` / `plan.sh`.
2. **Findings by Severity:**
   - **`[P0 - Blocker]`** Security hole, secret leak, cost-guard/budget failure, broken deploy/runtime contract, or spec violation that will break stage or violate Rules 1–10.
   - **`[P1 - High]`** Likely runtime failure on first `bootstrap.sh` / `apply.sh` / Cloud Build run (e.g., IAM missing permission, tenant hostname mismatch, UI-to-assistant route mismatch, billing currency mismatch).
   - **`[P2 - Medium]`** Edge cases, fragility, observability gaps, or maintainability issues.
   - **`[P3 - Nit]`** Minor cleanup or documentation polish.
   *(For every finding, cite `repo : path/to/file : line`, explain why it fails, and specify the exact fix.)*
3. **Rule 1–10 & Task 1.1–1.10 Compliance Matrix:** Pass / Partial / Fail table with 1-line evidence per item.
4. **Independent Test Execution Log:** Commands run and pass/fail counts.

