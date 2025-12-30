# Help Scout Helper — Final Implementation Plan (Implemented)

**AI Tagging & Re-tagging Service**

This document captures what has actually been shipped in this repository as of the current commit. It mirrors the original plan but documents the concrete behavior, guardrails, and tests that are already in place.

---

## Table of Contents

0. [Objective](#0-objective)
1. [Help Scout Integration Requirements](#1-help-scout-integration-requirements-hard-constraints)
2. [Help Scout API Endpoints](#2-help-scout-api-endpoints-we-rely-on-and-how-they-are-used)
3. [Tag Ownership, Allowlists, and Hygiene](#3-tag-ownership-allowlists-and-hygiene)
4. [Event → Processing Pipeline](#4-event--processing-pipeline-end-to-end)
5. [Classification Design](#5-classification-design-llm--deterministic-rules)
6. [Reliability, Idempotency, and Background Execution](#6-reliability-idempotency-and-background-execution)
7. [Authentication](#7-authentication-help-scout-oauth2)
8. [Data Model](#8-data-model-current)
9. [Privacy + Observability Guardrails](#9-privacy--observability-guardrails)
10. [Rollout Plan & Feature Flags](#10-rollout-plan--feature-flags)
11. [Key Concerns Addressed](#11-key-concerns-addressed-summary)

---

## 0) Objective

### Project context

The running service is a Rails 8.1 API-only app whose goal is to keep Help Scout conversation tags in sync with Clerky’s priority taxonomy:

- Webhooks for new conversations + replies are received at `POST /webhooks/help_scout` (`config/routes.rb`).
- Each event results in background classification that fetches the full conversation, asks an LLM for the appropriate priority/enhancers, applies deterministic enhancers, computes a diff, and updates Help Scout via the `PUT /conversations/:id/tags` API.
- The system **only owns** priority tags + priority enhancers defined in `lib/help_scout/tag_constants.rb`. All other tags are preserved verbatim.
- Reliability, security, and observability have been prioritized over shipping speed (see sections below for the shipped safeguards).

**Core tests:**
- Tag normalization/canonicalization: `spec/lib/help_scout/tag_constants_spec.rb`
- Tag diff logic: `spec/services/help_scout/tag_diff_engine_spec.rb`
- LLM parsing + fallbacks: `spec/services/help_scout/conversation_classifier_spec.rb`
- Help Scout API client behavior: `spec/services/help_scout/api_client_spec.rb`
- Webhook controller + signature verification: `spec/requests/webhooks/help_scout_spec.rb`
- Categorization job retries/idempotency/errors: `spec/jobs/help_scout_categorize_conversation_job_spec.rb`

---

## 1) Help Scout Integration Requirements (hard constraints)

| Requirement | Implementation |
|-------------|----------------|
| Webhook events | `HelpScout::WebhookIngestor::SUPPORTED_EVENTS` only accepts `convo.created`, `convo.customer.reply.created`, `convo.agent.reply.created` (see `app/services/help_scout/webhook_ingestor.rb`). Unsupported events are acknowledged but marked `skipped` so Help Scout does not retry. |
| Signature verification | `HelpScout::WebhookIngestor#verify_signature` builds the HMAC-SHA1 over the **raw request body**, Base64 encodes it, and compares via `ActiveSupport::SecurityUtils.secure_compare`. Missing or mismatched signatures instantly return `401`. |
| Fast webhook responses | `Webhooks::HelpScoutController#webhook_delivery` enqueues `HelpScoutCategorizeConversationJob` and returns `204 No Content` immediately; webhook tests assert sub-second responses. |
| Error semantics | Invalid payloads return `400`, invalid signatures return `401`, all other unexpected failures return `200` with logging so Help Scout does not delete the webhook (per API contract). |
| Tests | `spec/requests/webhooks/help_scout_spec.rb` exercises signature handling, supported/unsupported events, invalid payloads, and timing. |

---

## 2) Help Scout API Endpoints We Rely On (and how they are used)

| Endpoint | Usage |
|----------|-------|
| `POST /v2/oauth2/token` | `HelpScout::TokenManager` performs the client-credentials flow, caches the token with a 5‑minute buffer, and refreshes automatically on expiry or 401s. |
| `GET /v2/conversations/:id?embed=threads` | `HelpScout::ApiClient#get_conversation` fetches full context and follows 301 redirects for merged conversations. `HelpScoutCategorizeConversationJob` always requests embedded threads for deterministic enhancer logic. |
| `PUT /v2/conversations/:id/tags` | `HelpScout::ApiClient#update_tags` replaces the entire tag list. The method sanitizes blanks/duplicates, retries after resolving merged IDs (follow-up `GET` on 404), and surfaces HTTP errors via `HelpScout::ResponseHandler`. |
| (Optional) `GET /v2/conversations?query=…` | `HelpScout::ApiClient#fetch_unassigned_conversations` is implemented for future tooling but not part of the webhook flow yet. |

**Safety rails:** `HelpScout::ConnectionFactory` standardizes timeouts (10s open / 30s read) and retries 408/50x with exponential backoff (0.5s interval, 0.01s in tests). Rate limiting is never auto retried at the Faraday layer so the job can honor the `X-RateLimit-Retry-After` header.

---

## 3) Tag Ownership, Allowlists, and Hygiene

- **Managed tags:** The priority + enhancer tables in the original plan are codified as `Data` structs in `lib/help_scout/tag_constants.rb`. They power prompts, validation, and allowlists everywhere via helper methods like `priority_tag?`, `canonical_priority_tag`, etc.
- **Deterministic enhancers:** `priority enhancer 1+ day old` and `priority enhancer multiple emails` are flagged as deterministic via `DETERMINISTIC_ENHANCERS`. The LLM is instructed not to emit them, and `HelpScout::TagDiffEngine` recomputes them from thread metadata every run.
- **Normalization hygiene:** `TagConstants#normalize_tag` replaces unicode dash variants, collapses whitespace, and lowercases tags. Tests cover em-dash variants and case-insensitive comparisons.
- **Unmanaged tags:** `TagDiffEngine#compute` splits existing tags into managed/unmanaged sets and always concatenates `current_unmanaged + desired_managed` before updating Help Scout, ensuring we never drop tags we do not own.
- **Strict allowlisting:** `TagDiffEngine` and `ConversationClassifier` both validate outputs against allowlists and log unknown tags before dropping them. When the classifier returns `nil`/invalid priority tags, `TagDiffEngine` falls back to `DEFAULT_PRIORITY_TAG`.

Tests: `spec/lib/help_scout/tag_constants_spec.rb`, `spec/services/help_scout/tag_diff_engine_spec.rb`.

---

## 4) Event → Processing Pipeline (end-to-end)

1. **Webhook Controller** (`app/controllers/webhooks/help_scout_controller.rb`)
   - Reads raw body, header event/signature, delegates to `HelpScout::WebhookIngestor`.
   - Returns `204` on success, `401/400` on validation errors, `200` on unexpected failures to avoid webhook deletion.

2. **Webhook Ingestor** (`app/services/help_scout/webhook_ingestor.rb`)
   - Verifies signature, JSON parses payload, requires `conversation_id`.
   - Persists a `HelpScoutWebhookDelivery` record (AASM states: `received → enqueued → processed/skipped/failed`).
   - Filters unsupported events early, enqueues `HelpScoutCategorizeConversationJob` for supported ones.

3. **Background Job** (`app/jobs/help_scout_categorize_conversation_job.rb`)
   - Fetches conversation threads, checks idempotency via `HelpScoutConversationTagState#should_process?`.
   - Classifies via `HelpScout::ConversationClassifier`, merges deterministic enhancers through `HelpScout::TagDiffEngine`, and `PUT`s the full tag list (unless `HELPSCOUT_TAGGER_DRY_RUN` is true).
   - Re-prioritizes every time new activity arrives per Darby’s guidance; the state gate simply prevents duplicate work when no new information exists.
   - Records success/failure in tag state, updates webhook delivery status, and logs a concise summary.

**Tests:**
- Controller + ingress: `spec/requests/webhooks/help_scout_spec.rb`, `spec/services/help_scout/webhook_ingestor_spec.rb`.
- Job flow + retries + state transitions: `spec/jobs/help_scout_categorize_conversation_job_spec.rb`.

**Mailbox scope & conversation status:**
- Webhooks currently process every subscribed mailbox. Darby confirmed we can start with a single mailbox, so restrict webhook subscriptions (or add a mailbox filter) before production rollout if multiple mailboxes exist.
- Conversation `status` is intentionally ignored per Darby’s guidance; we process both active and pending threads so prioritization always reflects the latest information.

---

## 5) Classification Design (LLM + deterministic rules)

- **Prompting:** `HelpScout::ConversationClassifier` mixes `SYSTEM_TEMPLATE` + `USER_TEMPLATE` from `lib/help_scout/classification_prompt.rb`, injecting formatted priority/enhancer definitions and recent threads (up to 20, capped at ~8k characters each) with sender/direction metadata.
- **LLM client:** `Ai::Agents::OpenAiChatAgent` wraps the official OpenAI gem, sets `response_format: { type: "json_object" }`, low temperature (0.2), and defaults to the `gpt-5.2` model unless `LLM_MODEL` overrides it. Errors raise `AgentError` so jobs can retry.
- **Parsing:** Classifier strips markdown fences, enforces required keys, validates allowlisted tags, clamps `confidence`, truncates notes, and computes add/remove diffs itself (LLM only outputs the active set).
- **Fallback behavior:** LLM failures or invalid JSON produce an empty diff + `nil` priority; downstream `TagDiffEngine` swaps in `DEFAULT_PRIORITY_TAG` (`priority 8 general`, per Darby) so Help Scout continues to have a deterministic priority.
- **Deterministic enhancers:** `HelpScout::TagDiffEngine#compute_deterministic_enhancers` analyzes threads to add `priority enhancer 1+ day old` (last customer message >24h ago and unanswered) and `priority enhancer multiple emails` (>=2 customer messages since last agent reply).
- **Attachments:** Attachments are currently ignored for classification (per the original assumption); if attachment semantics become critical, extend the prompt builder to incorporate sanitized summaries.
- **Domain context:** The prompt includes a placeholder for expanded product/business context; fill this in once the canonical copy deck is ready so the LLM better understands Clerky’s focus areas.

**Tests:**
- `spec/services/help_scout/conversation_classifier_spec.rb` (prompt inputs, parsing, fallbacks).
- `spec/services/help_scout/tag_diff_engine_spec.rb` (allowlist enforcement, deterministic enhancers, diff correctness).
- Fixtures for LLM responses live under `spec/fixtures/llm_responses.json` to keep tests deterministic.

---

## 6) Reliability, Idempotency, and Background Execution

### Idempotency + state tracking
- `HelpScoutConversationTagState` stores `last_processed_activity_at`, last applied tags, and last run status/error (see `app/models/help_scout_conversation_tag_state.rb`).
- `HelpScoutCategorizeConversationJob` computes the latest thread timestamp and skips processing when it is `<= last_processed_activity_at`. Skipped runs transition state + delivery to `skipped` without touching the API.

### Retries + rate limits
- `HelpScoutCategorizeConversationJob` customizes retry behavior:
  - `rescue_from HelpScout::RateLimitError`: up to 5 retries honoring `retry_after` headers (falls back to ActiveJob’s polynomial backoff).
  - `retry_on` for `HelpScout::ServerError`, `HelpScout::NetworkError`, and `Ai::Agents::OpenAiChatAgent::AgentError` (3 attempts each).
  - `discard_on` for `HelpScout::NotFoundError` (deleted/merged) and `HelpScout::AccessDeniedError` (permanent failure) with explicit delivery transitions.
- `HelpScout::ResponseHandler` raises typed errors for 301/401/403/404/429/5xx so the job can react appropriately; 429 specifically includes `retry_after` parsing.

### Kill switches + dry runs
- `HELPSCOUT_TAGGER_ENABLED`: skips the entire job without API calls when set to `false` (safe kill switch).
- `HELPSCOUT_TAGGER_DRY_RUN`: logs proposed tag changes but does not call `update_tags`.

### Networking safeguards
- `HelpScout::ConnectionFactory` uses strict timeouts, limited retries, and logs each retry attempt.
- `HelpScout::ApiClient` sanitizes outgoing tags, follows 301s, resolves 404s via follow-up `GET`, and captures errors to Sentry (if configured) with minimal context.
- Token fetching has its own Faraday client with dedicated timeouts.

### Testing coverage
- `spec/services/help_scout/api_client_spec.rb` and `spec/services/help_scout/connection_factory_spec.rb` validate retry/timeout behavior.
- `spec/jobs/help_scout_categorize_conversation_job_spec.rb` covers rate limits, retries, kill switches, dry run, and discard scenarios.

---

## 7) Authentication (Help Scout OAuth2)

- `HelpScout::TokenManager` performs the client-credentials flow using `HELPSCOUT_APP_ID` + `HELPSCOUT_APP_SECRET` (required ENV).
- Tokens are cached in-memory behind a `Mutex`, with expiry tracked as `expires_in - 5 minutes` (buffer via `EXPIRY_BUFFER`).
- Any API call that sees a 401 invalidates the token and retries once.
- Token fetch errors raise typed `HelpScout::NetworkError`/`UnauthorizedError` so they can be retried or bubbled up appropriately.

Tests: `spec/services/help_scout/token_manager_spec.rb`.

---

## 8) Data Model (current)

| Table | Purpose |
|-------|---------|
| `help_scout_webhook_deliveries` | Records each webhook event with `conversation_id`, `event_name`, signature validity, timestamps, and status enum (`received/enqueued/processed/skipped/failed`). Provides AASM-driven lifecycle updates for observability. |
| `help_scout_conversation_tag_states` | Stores per-conversation watermark + last applied tags + last run status/error for idempotency and troubleshooting. |

Both migrations live under `db/migrate/20251224*_create_help_scout_*.rb` and include the necessary indexes (conversation ID + received_at, unique constraint on tag state conversation IDs).

> `help_scout_tagging_runs` mentioned in the original plan has not been implemented yet; add it when we need historical run metadata beyond what `help_scout_conversation_tag_states` provides.

---

## 9) Privacy + Observability Guardrails

- **Logging:** Controllers and jobs log only conversation IDs, event names, status transitions, retry reasons, and managed-tag diffs. Message bodies or customer PII are never logged.
- **Sentry:** Optional; `HelpScout::WebhookIngestor`, `HelpScout::ApiClient`, `HelpScoutCategorizeConversationJob`, and `HelpScout::ResponseHandler` all guard `capture_exception` calls behind `defined?(Sentry) && Sentry.initialized?`, passing only IDs/operation names.
- **Metrics hooks:** Not yet implemented, but the data stored in `help_scout_webhook_deliveries` + `help_scout_conversation_tag_states` is enough to build dashboards.

---

## 10) Rollout Plan & Feature Flags

1. **Dry-run mode** – Set `HELPSCOUT_TAGGER_DRY_RUN=true` to exercise the full flow (LLM + diff) while logging the would-be payload instead of calling Help Scout. Already used in specs.
2. **Kill switch** – `HELPSCOUT_TAGGER_ENABLED=false` short-circuits the job safely (no API calls, webhook delivery transitions to `skipped`).
3. **Canary deployment** – Deploy the service with dry-run on, inspect logs + `help_scout_conversation_tag_states`, then enable writes for a single mailbox by restricting webhook subscriptions if needed.
4. **Full rollout** – Enable writes broadly once confidence is high, monitor retry/error dashboards (delivery statuses + last_error_code) and Sidekiq metrics.
5. **Iteration** – Update prompts/allowlists, add deterministic heuristics, or tune retry policies based on captured state + logs.

---

## 11) Key Concerns Addressed (summary)

| Concern | Implementation |
|---------|----------------|
| Update Tags replaces the full list | Current unmanaged tags are concatenated with desired managed tags before every update (`HelpScout::TagDiffEngine`). |
| Preventing garbage tags | Conversation classifier + tag diff engine both validate against allowlists; invalid tags are logged and dropped. |
| Webhook security + fast responses | Raw-body HMAC verification, minimal controller work, and background jobs keep responses sub-second. |
| Idempotency without Sidekiq Pro | `help_scout_conversation_tag_states` watermark most recent activity timestamps; jobs skip when no new activity is detected. |
| Rate limits + retries | Typed `HelpScout::RateLimitError` carries `retry_after`; job retries respect it, while Faraday does not auto retry 429s. Server/network/LLM retries are bounded (max 3) to reduce blast radius. |
| Merged conversations / 404s | `HelpScout::ApiClient#update_tags` resolves 404s by fetching the conversation, following redirects, and retrying the PUT against the new ID. |
| Observability | `HelpScoutWebhookDelivery` + `HelpScoutConversationTagState` capture per-event + per-conversation history; logging emphasizes status transitions and tag diffs without sensitive content. |
| Safe fallbacks | LLM failures fall back to `priority 8 general`, deterministic enhancers ensure stale tickets are escalated even if the LLM omits them, and kill switches/dry runs allow instant rollback. |

---

## Appendix

### Key Constants

See `lib/help_scout/tag_constants.rb` for the canonical definitions of priority/enhancer tags, deterministic enhancers, allowlists, and helper methods (`DEFAULT_PRIORITY_TAG`, etc.).

### Environment Variables

| Variable | Description |
|----------|-------------|
| `HELPSCOUT_APP_ID` / `HELPSCOUT_APP_SECRET` | OAuth client credentials (required). |
| `HELPSCOUT_WEBHOOK_SECRET` | Shared secret used for webhook HMAC verification. |
| `OPENAI_API_KEY` | OpenAI credential for `Ai::Agents::OpenAiChatAgent`. |
| `LLM_MODEL` | Optional override for the OpenAI model (defaults to `gpt-5.2`). |
| `HELPSCOUT_TAGGER_ENABLED` | Kill switch (`true` by default). |
| `HELPSCOUT_TAGGER_DRY_RUN` | Dry-run flag (`false` by default). |
| `SENTRY_DSN`, `SENTRY_TRACES_SAMPLE_RATE` | Optional error/trace reporting. |
| Redis/DB env vars (`REDIS_URL`, `DATABASE_*`) | Standard Rails configuration; see `README.md`. |
