# Request Service

Rails **API-only** app that accepts **asynchronous** work units (`AsyncRequest`), deduplicates concurrent and replayed clients using **idempotency keys** and **payload digests**, and processes them in the background with **Sidekiq**. State transitions are **locked** in PostgreSQL so concurrent HTTP requests, cancels, and workers stay consistent.

---

## Prerequisites

| Requirement | Notes |
|-------------|--------|
| **Ruby** | 3.3.5 (see `.ruby-version`) |
| **PostgreSQL** | Active Record database |
| **Redis** | Required for **Sidekiq** job storage |
| **Bundler** | Gem install |

---

## Quick start

```bash
# 1. Install gems
bundle install

# 2. Configure database (edit config/database.yml or use DATABASE_URL), then:
bin/rails db:prepare

# 3. Terminal A — API
bin/rails server
# default: http://localhost:3000

# 4. Terminal B — background workers (required for processing)
bundle exec sidekiq -C config/sidekiq.yml
```

Optional one-shot setup (installs gems, prepares DB, clears logs; then starts **only** the web server unless you change it):

```bash
bin/setup --skip-server   # then start server + sidekiq as above
```

---

## Architecture

```mermaid
flowchart LR
  Client -->|POST GET cancel| API["Api::V1::AsyncRequestsController"]
  API --> CS[CreateService]
  API --> Show[ShowService]
  API --> Canc[CancelService]
  CS --> AR[(AsyncRequest)]
  Show --> AR
  Canc --> AR
  CS -->|perform_async id| Q[Redis / Sidekiq]
  Q --> PJ[ProcessJob]
  PJ --> AR
  PJ --> RP[RequestProcessor]
  RP --> EXT[ExternalApiClient]
```

- **HTTP layer:** Thin controllers, strong params, centralized errors in `Api::V1::BaseController`.
- **Writes:** `CreateService` / `CancelService` (injectable model, job class, logger).
- **Background:** `AsyncRequests::ProcessJob` claims a row with `FOR UPDATE`, runs `RequestProcessor`, then marks `completed` or `failed`.
- **Read:** `ShowService` exposes a **safe** JSON view (no `payload_digest`; large `response` JSON may be truncated).
- **Downstream:** If **`ASYNC_REQUEST_DOWNSTREAM_URL`** is unset, `ExternalApiClient` runs in **stub** mode (bounded simulated latency + test flags). If set, it **POSTs JSON** with **`Idempotency-Key`**, **open/read/write timeouts**, **4xx → non-retryable**, **5xx/timeouts → retryable**.

---

## Idempotency and deduplication

1. **`idempotency_key`** (required, unique per row): Replaying the **same key** with the **same payload** returns **202** and the **same** `id`. Same key with a **different** payload returns **409 Conflict** (`duplicate_idempotency_key`).
2. **`payload_digest`:** SHA-256 of a **canonical JSON** form of `payload` (sorted object keys). Set in a `before_validation` callback.
3. **Inflight dedupe:** While any row with the same digest is **`pending`** or **`processing`**, a second create with a **different** `idempotency_key` but the **same** payload is folded into that existing row (partial **unique index** on `payload_digest` for those statuses). After **`completed`**, **`cancelled`**, or **`failed`**, a new row with the same payload is allowed (new idempotency key).

---

## Retries and failures

- **Sidekiq:** `ProcessJob` uses `retry: 5` and queue **`async_requests`** (see `config/sidekiq.yml`).
- **Transient errors:** Exception → row set to **`failed`**, error stored in **`response`**, exception **re-raised** → Sidekiq retries. The next run moves **`failed` → `processing`** and runs downstream again (downstream should be **idempotent** on `idempotency_key`).
- **Permanent errors:** Raise `AsyncRequests::Errors::NonRetryableProcessingError` from the processor/client. The job persists **`failed`** with **`permanent: true`** in `response` and raises **`Sidekiq::JobRetry::Skip`** so Sidekiq does **not** retry.
- **Stale `processing`:** If a worker dies after claiming a row, `processing` can be **reclaimed** when the time lease is older than **`ASYNC_REQUEST_STALE_PROCESSING_SECONDS`**. **`processing_lease_jid`** (Sidekiq `jid` when present) prevents a **second live worker** from taking a **fresh** lease owned by another job; the **same `jid`** may resume after a crash without resetting the row to `pending`.
- **Failure metadata:** Each persisted failure increments **`failure_attempt_count`**, sets **`last_error_at`** / **`last_error_class`**. When Sidekiq exhausts retries, **`sidekiq_retries_exhausted`** sets **`retries_exhausted_at`** and logs. While **`failed`** with **`retries_exhausted_at` nil** and **`permanent` absent**, **`may_sidekiq_retry`** on **`GET`** may still be **true** (Sidekiq may retry).

---

## Cancellation

- **`POST /api/v1/async_requests/:id/cancel`** sets **`cancelled`** for **`pending`** / **`processing`** (row lock + reload).
- **`completed`**, **`failed`**, or already **`cancelled`** rows are left unchanged (idempotent cancel response).
- A running thread may still finish **downstream** I/O after cancel, but the job **does not** persist **`completed`** if the row is **`cancelled`** when it tries to complete.

---

## Environment variables

| Variable | Default | Purpose |
|----------|---------|---------|
| `DATABASE_URL` | — | Postgres connection (or use `config/database.yml`) |
| `CORS_ORIGINS` | *(empty)* | Comma-separated allowed origins for `/api/v1/*`. Empty allows **`*`** (see `config/initializers/cors.rb` — tighten in production). |
| `ASYNC_REQUEST_STALE_PROCESSING_SECONDS` | `1800` | Max age (seconds, clamped **60–86400**) of a `processing` lease before another job may reclaim it. |
| `ASYNC_REQUEST_SIMULATED_LATENCY_MS` | `0` | Stub-mode sleep only; capped at **30000** ms. |
| `ASYNC_REQUEST_DOWNSTREAM_URL` | *(empty)* | If set, `ExternalApiClient` POSTs JSON here (HTTPS supported). |
| `ASYNC_REQUEST_DOWNSTREAM_OPEN_TIMEOUT_S` | `5` | HTTP open timeout (clamped). |
| `ASYNC_REQUEST_DOWNSTREAM_READ_TIMEOUT_S` | `30` | HTTP read/write timeout (clamped). |
| `RAILS_LOG_LEVEL` | `info` | Production log level. |
| `PORT` | `3000` | Puma bind port. |
| `RAILS_MAX_THREADS` | `3` | Puma threads. |

Redis URL for Sidekiq typically comes from **`REDIS_URL`** or Sidekiq’s default (`redis://localhost:6379/0`) depending on your `config/initializers` — confirm in your deployment.

---

## API

Base URL: **`/api/v1`**. Use **`Content-Type: application/json`**.

### Create async request

**`POST /api/v1/async_requests`**

Body:

```json
{
  "async_request": {
    "idempotency_key": "order-123-step-1",
    "payload": { "foo": "bar" }
  }
}
```

**202 Accepted** — success:

```json
{ "id": 1, "status": "pending" }
```

**400** — missing/invalid params (`bad_request` with `message` string and `details` array).  
**409** — same `idempotency_key` with different payload (`duplicate_idempotency_key`), or rare digest race (`conflict` / `InflightDedupeRaceError` — retry the same request).  
**500** — unexpected server error (generic JSON message; details in logs).

Create **`payload`** is capped at **512 KB** serialized JSON (`AsyncRequest::MAX_PAYLOAD_JSON_BYTES`).

### Show async request (poll)

**`GET /api/v1/async_requests/:id`**

**200 OK** — example fields:

```json
{
  "id": 1,
  "idempotency_key": "order-123-step-1",
  "status": "completed",
  "payload": { "foo": "bar" },
  "response": { "processed": true, "payload": { "foo": "bar" }, "mode": "stub" },
  "processed_at": "2026-03-25T12:00:00Z",
  "created_at": "...",
  "updated_at": "...",
  "processing_started_at": null,
  "failure_attempt_count": 0,
  "last_error_at": null,
  "last_error_class": null,
  "retries_exhausted_at": null,
  "may_sidekiq_retry": false
}
```

Oversized **`response`** JSON is replaced with **`truncated`**, **`byte_size`**, **`preview`**.  
**404** — unknown id.

### Cancel

**`POST /api/v1/async_requests/:id/cancel`**

**202 Accepted:**

```json
{ "id": 1, "status": "cancelled" }
```

If the row was already **`completed`** / **`failed`**, the JSON reflects the **unchanged** status.  
**404** — unknown id.

### Health

**`GET /up`** — load balancer liveness.

---

## Curl examples (local)

Set a base URL (adjust host/port if needed):

```bash
export BASE=http://localhost:3000
```

**Health**

```bash
curl -sS "$BASE/up"
```

**Create** (202 + `id` — use Sidekiq in another terminal or row stays `pending`)

```bash
curl -sS -w "\nHTTP %{http_code}\n" -X POST "$BASE/api/v1/async_requests" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json" \
  -d '{"async_request":{"idempotency_key":"curl-demo-1","payload":{"foo":"bar"}}}'
```

**Show** (replace `1` with the `id` from create)

```bash
curl -sS -w "\nHTTP %{http_code}\n" "$BASE/api/v1/async_requests/1" \
  -H "Accept: application/json"
```

**Cancel**

```bash
curl -sS -w "\nHTTP %{http_code}\n" -X POST "$BASE/api/v1/async_requests/1/cancel" \
  -H "Accept: application/json"
```

**409 — same idempotency key, different payload**

```bash
curl -sS -w "\nHTTP %{http_code}\n" -X POST "$BASE/api/v1/async_requests" \
  -H "Content-Type: application/json" \
  -d '{"async_request":{"idempotency_key":"curl-demo-1","payload":{"foo":"changed"}}}'
```

**404 — unknown id**

```bash
curl -sS -w "\nHTTP %{http_code}\n" "$BASE/api/v1/async_requests/999999" \
  -H "Accept: application/json"
```

**Stub: retryable failure** (new idempotency key)

```bash
curl -sS -X POST "$BASE/api/v1/async_requests" \
  -H "Content-Type: application/json" \
  -d '{"async_request":{"idempotency_key":"curl-fail-1","payload":{"should_fail":true}}}'
```

**Stub: permanent failure (no Sidekiq retry)**

```bash
curl -sS -X POST "$BASE/api/v1/async_requests" \
  -H "Content-Type: application/json" \
  -d '{"async_request":{"idempotency_key":"curl-perm-1","payload":{"permanent_failure":true}}}'
```

From a browser SPA, set **`Origin`** to a host allowed by **`CORS_ORIGINS`** (or use `*` in dev only).

---

## Design trade-offs

| Choice | Benefit | Cost / risk |
|--------|---------|-------------|
| **At-least-once** processing | Simple mental model; survives crashes and retries | Downstream must be **idempotent** on `idempotency_key` (or you accept duplicates). |
| **Time + Sidekiq `jid` lease** | Recovers stuck `processing`; blocks two live workers on same row | Very **slow** jobs can be reclaimed while still running if they exceed **`ASYNC_REQUEST_STALE_PROCESSING_SECONDS`** — tune above p99 runtime or add heartbeats. |
| **`failed` row while Sidekiq retries** | Clear last error in DB for support | **`may_sidekiq_retry`** is heuristic until **`retries_exhausted_at`** is set. |
| **Enqueue in service (not `after_commit`)** | Easy to follow | If **Redis** is down after `INSERT`, row can be **`pending`** without a job — replays / dedupe paths try to re-enqueue. |
| **Digest-based inflight dedupe** | One inflight row per equivalent payload | Different keys with same payload share one row — intended; clients must understand **202** points at existing `id`. |
| **Polling (`GET`) only** | Simple to implement | No **push** notifications; clients poll or use separate messaging. |
| **No auth in app** | Fast to ship | **Not** safe on the public internet without API gateway / JWT / keys. |
| **Payload cap (512 KB)** | Protects DB and digest CPU | Huge documents need **object storage** + reference in `payload`. |

---

## Possible enhancements

- **Security:** API keys, OAuth2, mTLS, or gateway auth; **rate limiting** (Rack::Attack / edge).
- **Reliability:** **Transactional outbox** or **`after_commit`** enqueue so DB commit and job enqueue align; **Sidekiq unique jobs** for `async_request_id` to cut duplicate enqueues.
- **Observability:** OpenTelemetry traces (**request id** → job tags), **metrics** (latency, failures by class), **structured JSON logs**, dashboards on **`retries_exhausted_at`**.
- **Product:** **Webhooks** or SSE when status changes; **DELETE** or **PATCH** semantics for cancel; **OpenAPI** / **JSON:API** spec; **admin** list endpoint with pagination (index on **`status`, `created_at`** already helps).
- **Processing:** **Heartbeat** column updated during long downstream calls; **dynamic stale window** per tenant; **dead-letter** queue and replay UI.
- **Data:** **JSON Schema** validation on `payload`; encrypt sensitive columns; **soft delete** instead of hard delete for audit.
- **Stack:** Migrate **Sidekiq 9** testing API; **`solid_queue`** if you want DB-backed jobs instead of Redis.

---

## Demo / test payload flags (stub mode only)

When **`ASYNC_REQUEST_DOWNSTREAM_URL`** is unset, you can use in **`payload`** for local testing:

- `"should_fail": true` — raises retryable downstream error (`DownstreamFailure`).
- `"permanent_failure": true` — raises `NonRetryableProcessingError` (no Sidekiq retry).

---

## Tests

```bash
bin/rails test
bin/rails zeitwerk:check
```

Tests use **Sidekiq::Testing.fake!** (no live Redis required for the suite).

---

## Edge cases (summary)

| Scenario | Behavior |
|----------|----------|
| Concurrent duplicate creates | DB uniqueness + `RecordNotUnique` / `RecordInvalid` handling in `CreateService`. |
| Duplicate Sidekiq jobs for one id | Row **`FOR UPDATE`**; only one worker runs `process` for a fresh lease. |
| Cancel during processing | Row **`cancelled`**; completion step skipped after downstream returns. |
| Slow jobs | If runtime exceeds stale window, reclaim may run duplicate downstream — **idempotent partner APIs** required. |
| Same Sidekiq `jid` + `processing` | Job may **resume** without going back to `pending` if the lease is still fresh and **`processing_lease_jid`** matches. |
| Sidekiq retries exhausted | **`retries_exhausted_at`** set; Rails logger error line with `async_request_id`. |

---

## Project layout (feature slice)

```
app/controllers/api/v1/async_requests_controller.rb
app/jobs/async_requests/process_job.rb
app/models/async_request.rb
app/services/async_requests/
  create_service.rb
  cancel_service.rb
  show_service.rb
  create_request_payload.rb
  errors.rb
  processors/
  utils/
```

---

## License

See repository metadata (add a `LICENSE` file if you need an explicit license).
