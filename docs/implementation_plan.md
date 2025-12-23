# Help Scout Helper — Final Implementation Plan

**AI Tagging & Re-tagging Service**

---

## Table of Contents

0. [Objective](#0-objective)
1. [Help Scout Integration Requirements](#1-help-scout-integration-requirements-hard-constraints)
2. [Help Scout API Endpoints](#2-help-scout-api-endpoints-we-rely-on-and-how-to-use-them-safely)
3. [Tag Ownership, Allowlists, and Hygiene](#3-tag-ownership-allowlists-and-hygiene)
4. [Event → Processing Pipeline](#4-event--processing-pipeline-end-to-end)
5. [Classification Design](#5-classification-design-llm--deterministic-rules)
6. [Reliability, Idempotency, and Implementation](#6-reliability-idempotency-and-no-sidekiq-pro-implementation)
7. [Authentication](#7-authentication-help-scout-oauth2)
8. [Data Model](#8-data-model-minimal-sufficient)
9. [Privacy + Observability Guardrails](#9-privacy--observability-guardrails)
10. [Rollout Plan](#10-rollout-plan)
11. [Key Concerns Addressed](#key-concerns-addressed-summary)

---

## 0) Objective

## Project context

Ultimate Goal: Reduce support load by automatically setting/updating Help Scout ticket prioritization tags whenever new messages arrive in a conversation.

Manually setting/updating tags is time-consuming and tags get stale as conversations evolve. This service should:
- detect when a new message is added to a conversation
- compute the correct current priority + enhancers from the full conversation context
- update Help Scout tags to match (add missing, remove stale)
- do this reliably and safely (idempotent, retry-safe, observable)

Help Scout API docs: https://developer.helpscout.com/mailbox-api/

This service will manage only:

- **Exactly one** priority tag (`priority 1 …` through `priority 12 …`)
- **Zero or more** priority enhancer tags (`priority enhancer …`)

It will **preserve all other (unmanaged) tags**.

---

## 1) Help Scout Integration Requirements (hard constraints)

### 1.1 Webhook triggers (what events we listen to)

Subscribe to Help Scout webhook events that correspond to "new context":

- `convo.created`
- `convo.customer.reply.created`
- `convo.agent.reply.created`

These three are sufficient to keep tags current as the customer or agent changes the situation.

**Avoid subscribing to `convo.tags` initially** to reduce risk of a feedback loop (our own writes triggering more runs). If you later add it, you must include loop prevention (see §6.4).

### 1.2 Webhook security: signature verification must use the raw body

Help Scout includes:
- `X-HelpScout-Event`
- `X-HelpScout-Signature`

Verification is done by computing an HMAC (SHA1) over the **raw request body** and comparing it to the header value; Help Scout explicitly notes this must be based on the raw body (and mentions non-ASCII handling concerns).

### 1.3 Webhook response requirements (reliability)

To mark a webhook successful, your endpoint must return an HTTP status **200–299**; Help Scout discards response bodies.

- A status code of **410** deactivates/deletes the webhook
- Failed events are retried up to **10 times**, then discarded
- Webhooks can be **auto-deactivated** if too many events are discarded

**Implication:** The controller must enqueue background work and return 2xx quickly.

---

## 2) Help Scout API Endpoints We Rely On (and how to use them safely)

### 2.1 Update Tags is full replacement (critical)

Help Scout's Update Tags endpoint requires sending the **entire tag list** for the conversation; any existing tags not included will be removed.

```
PUT /v2/conversations/{conversationId}/tags
Content-Type: application/json

{ "tags": ["tag a", "tag b"] }
```

It returns **204 No Content**.

**Also critical:** If a tag doesn't exist, Help Scout will **create it and apply it**.

→ This makes strict allowlisting non-negotiable (see §3.3).

### 2.2 Moved/merged conversations

If a conversation is merged, the old ID may stop working. Help Scout documents that:
- `Get Conversation` can return **301 Moved Permanently** with a `Location` header for the new URI
- `Update Tags` may return **404**

Recommended workaround: call Get Conversation to find the new location.

**Plan:** On Update Tags 404, perform a Get Conversation lookup and retry against the new ID/URI if available.

---

## 3) Tag Ownership, Allowlists, and Hygiene

### 3.1 Managed tags (only these may be added/removed)

**Priority tags (exactly one):**

| Tag |
|-----|
| `priority 1 current / impending legal crisis` |
| `priority 2 current / impending poor experience` |
| `priority 3 gating incorporation` |
| `priority 4 attorney pre-sales` |
| `priority 5 incorporation pre-sales` |
| `priority 6 gating general document set` |
| `priority 7 existing corporation pre-sales` |
| `priority 8 general` |
| `priority 9 courtesy mistake/change assistance` |
| `priority 10 poor fit pre-sales` |
| `priority 11 courtesy assistance` |
| `priority 12 least urgent` |

**Note:** Only use `priority 10 poor fit pre-sales` when Clerky does not have products that serve the type of business (not merely “unsupported specifics”). If they might want to form a Delaware C-corp, default to `priority 5 incorporation pre-sales` in most cases.

**Enhancers (0+):**

| Color | Tag |
|-------|-----|
| RED | `priority enhancer time sensitive` |
| RED | `priority enhancer customer worried` |
| RED | `priority enhancer vip` |
| RED | `priority enhancer attorney involved` |
| ORANGE | `priority enhancer super quick` |
| ORANGE | `priority enhancer accelerator on thread` |
| ORANGE | `priority enhancer multiple emails` |
| YELLOW | `priority enhancer canned response` |
| YELLOW | `priority enhancer request info` |
| YELLOW | `priority enhancer 1+ day old` |


### Sorting behavior (for humans)
Support is sorted by:
1) enhancer (red > orange > yellow > none), then
2) priority number (1 is most urgent), then
3) date (older first)

(We don’t necessarily implement sorting in this service; we must maintain accurate tags.)

### 3.2 Unmanaged tags (must be preserved)

Everything else currently on the conversation must remain untouched. Because Update Tags replaces the full list, we preserve unmanaged tags by always reading current tags and writing back:

```
unmanaged + desired_managed
```

### 3.3 Strict allowlisting (prevents "garbage tags")

Because Update Tags can create tags that don't exist, typos (or LLM hallucinations) would permanently create new tags.

**Rule:** Only ever write tags from:

```
PRIORITY_TAGS ∪ ENHANCER_TAGS ∪ (current_unmanaged_tags from Help Scout)
```

Anything else is dropped and logged as an error.

### 3.4 Colors / tag styling

Help Scout tag "colors/styles" are **not set through Update Tags**; that endpoint only applies tag strings.

Additionally, Help Scout has been evolving tag style fields (e.g., `color` being deprecated in favor of `TagStyles` in some APIs).

**Recommendation:**
- Pre-create all managed tags in Help Scout with the desired colors/styles
- Do not build logic that depends on tag color/style fields

---

## 4) Event → Processing Pipeline (end-to-end)

### 4.1 Webhook controller (fast path)

`POST /webhooks/help_scout`

1. Read raw body bytes
2. Verify `X-HelpScout-Signature` against raw body
3. Extract event name from `X-HelpScout-Event`
4. Extract `conversation_id` from payload
5. Persist minimal delivery record (optional but useful)
6. Enqueue background job: `CategorizeConversationJob(conversation_id, event_name, received_at)`
7. Return **HTTP 204** (or 200) quickly (success range is 200–299)

### 4.2 Background job (slow path)

For each job run:

1. Fetch conversation context (prefer Get Conversation + threads; don't rely solely on webhook payload)
2. Apply idempotency gate (see §6.1)
3. Build LLM prompt input from subject + recent threads (trimmed)
4. Call LLM → get desired priority + enhancers (strict JSON)
5. Validate / sanitize output with allowlist
6. Optionally apply deterministic enhancers (§5.2)
7. Compute `final_tag_list = current_unmanaged + desired_managed`
8. `PUT /v2/conversations/{id}/tags` with the full list
9. Record run result + watermark

---

## 5) Classification Design (LLM + deterministic rules)

### 5.1 LLM output contract (must be machine-parseable)

Require strict JSON:

```json
{
  "priority_tag": "priority 8 general",
  "enhancer_tags": ["priority enhancer request info"],
  "confidence": 0.72,
  "notes": "1–3 short sentences; no sensitive customer data."
}
```

**Validation rules:**
- `priority_tag` must be in the priority allowlist; else fallback to `priority 8 general`
- `enhancer_tags` must be subset of enhancer allowlist; drop unknowns
- Enforce "exactly one priority tag" in final managed set
- Priority enhancer tags should be a set: add/remove to match LLM output.
- Never remove unrelated tags (anything not in priority tag list or enhancer list).
- Tag updates should be **idempotent**: applying the same event twice must lead to the same final tags.

**Current implementation (Day 1):**
- `Ai::Agents::OpenAiChatAgent` wraps the OpenAI SDK with json_object responses, sane defaults, and explicit error handling.
- `HelpScout::ConversationClassifier` builds prompts (via `HelpScout::ClassificationPrompt`), calls the agent, validates tags against `HelpScout::TagConstants`, and exposes both strict and fallback classification entry points.
- Deterministic enhancers are filtered so the LLM never writes them directly; future jobs will re-apply them using conversation metadata.

---

### Tag hygiene
Historically special characters like “ — ” caused duplicate tags. Use exact canonical tag names above (no special punctuation). Treat tags as case-insensitive when comparing, but write canonical strings.

---

### Behavioral heuristics (initial)
These are guidance for prompts; the model can deviate but should generally follow:
- “customer worried” if anxiety/urgency/fear of consequences, repeated follow-ups, panic language.
- “time sensitive” if mentions deadlines, imminent filings, launch, investor deadline, legal deadlines.
- “attorney involved” if an attorney is explicitly participating or referenced as advising.
- “vip” if sender is known VIP (we may later provide a VIP list; for now keep off by default unless explicit).
- “super quick” if simple request that can be solved in one reply; agent may use this to grab quick wins.
- “multiple emails” if many customer messages since last agent reply.
- “canned response” if clearly answered by a standard macro (we’ll refine when we have macro mapping).
- “request info” if we’re waiting on customer details / missing info blocks resolution.
- “1+ day old” if last customer message is older than 24 hours and still unaddressed (use timestamps).

Priority selection:
- choose the most urgent “topic” priority; use priority enhancers to represent modifiers.
- apply “poor fit pre-sales” only when Clerky truly can’t serve the business type.

---

### 5.2 Deterministic enhancers (recommended)

Two enhancers should be computed **deterministically** from thread timing/counts (less token usage, more consistent):

- `priority enhancer 1+ day old`
- `priority enhancer multiple emails`

LLM can still propose them, but the service should finalize them deterministically based on fetched thread metadata.

---

## 6) Reliability, Idempotency, and "No Sidekiq Pro" Implementation

### 6.1 Idempotency without Sidekiq Pro job uniqueness

**Do not depend on Sidekiq Pro unique jobs.** Instead, enforce idempotency at the application/data layer:

- Store `last_processed_activity_at` per conversation (e.g., max thread timestamp or conversation "user updated" timestamp if available in the fetched conversation object)
- In each job:
  1. Fetch conversation
  2. Compute `current_activity_at`
  3. If `current_activity_at <= last_processed_activity_at`: **no-op**
  4. Else proceed and update watermark after successful run

This makes repeated webhook deliveries converge to the same final tags.

### 6.2 Background job runner options (no Pro)

Any of these work without Sidekiq Pro:
- Rails ActiveJob + Sidekiq OSS
- GoodJob (Postgres-backed)
- Solid Queue (if Rails version supports it)

### 6.3 Rate limiting + retries

- Help Scout rate limits are shared per account, and **write requests count as 2**
- On 429, use `X-RateLimit-Retry-After` (seconds) to delay retry
- Implement retries with backoff for:
  - Help Scout 429, transient 5xx
  - LLM transient failures/timeouts

### 6.4 Feedback loop prevention

If you later listen to `convo.tags`, you must prevent loops by ignoring events that match your own last write fingerprint (e.g., hash of managed tags you last applied).

**For now, simplest:** Don't subscribe to `convo.tags`.

---

## 7) Authentication (Help Scout OAuth2)

- Use **OAuth 2.0**
- Help Scout supports Authorization Code and Client Credentials; **client credentials is explicitly for internal integrations**
- Token endpoint: `POST https://api.helpscout.net/v2/oauth2/token`
- Tokens are valid for about **2 days** (`expires_in: 172800`), and expiration is indicated by HTTP 401
- Cache the token until expiry (refresh on 401)

---

## 8) Data Model (minimal, sufficient)

### 8.1 `help_scout_webhook_deliveries` (optional but useful)

| Column | Type | Notes |
|--------|------|-------|
| id | bigint | PK |
| conversation_id | integer | |
| event_name | string | |
| received_at | datetime | |
| signature_valid | boolean | |
| status | enum | received, enqueued, skipped, error |

### 8.2 `help_scout_conversation_tag_states` (recommended)

| Column | Type | Notes |
|--------|------|-------|
| conversation_id | integer | unique |
| last_processed_activity_at | datetime | |
| last_applied_priority_tag | string | |
| last_applied_enhancer_tags | jsonb | array |
| last_run_status | enum | ok, skipped, failed |
| last_error_code | string | |
| last_error_at | datetime | |

### 8.3 `help_scout_tagging_runs` (optional)

Store only safe metadata (no message bodies).

| Column | Type | Notes |
|--------|------|-------|
| id | bigint | PK |
| conversation_id | integer | |
| ran_at | datetime | |
| llm_model | string | |
| confidence | decimal | |
| result_priority_tag | string | |
| result_enhancer_tags | jsonb | array |
| notes | text | short, sanitized |
| tag_diff_summary | jsonb | added/removed managed tags only |
| status | enum | |
| error_message | string | |

---

## 9) Privacy + Observability Guardrails

**Log only:**
- `conversation_id`, `event_name`
- API status codes
- timing/durations
- managed-tag diff (added/removed managed tags only)
- LLM model name + confidence + short sanitized notes

**Avoid logging:**
- full thread bodies / customer PII

---

## 10) Rollout Plan

1. **Dry-run mode** — compute + log diffs, don't write tags
2. **Canary writes** — one mailbox/folder
3. **Full rollout**
4. **Iterate** on prompts and thresholds after observing real classifications

---

## Key Concerns Addressed (summary)

| Concern | How Addressed |
|---------|---------------|
| **Update Tags replaces the full tag list** | Preserve unmanaged tags every time |
| **Update Tags can create tags** | Strict allowlist required |
| **Webhook verification must use raw body** | Implement raw-body HMAC verification |
| **Webhook success requires 200–299** | Controller must be fast and reliable |
| **Failure retry semantics** | Up to 10 retries; avoid 410 (deletes webhook) |
| **No Sidekiq Pro** | Idempotency via DB watermark; use Sidekiq OSS / GoodJob / Solid Queue |
| **Rate limiting** | Handle 429 with `X-RateLimit-Retry-After`; writes count as 2 |
| **Merged conversations** | Handle 404 on tag update by resolving new location via Get Conversation |

---

## Appendix

### Quick Reference: Planned File Structure

```
Controllers:
  app/controllers/webhooks/help_scout_controller.rb

Services:
  app/services/ai/agents/open_ai_chat_agent.rb
  app/services/help_scout/conversation_classifier.rb
  app/services/help_scout/api_client.rb
  app/services/help_scout/token_provider.rb
  app/services/help_scout/signature_verifier.rb
  app/services/help_scout/webhook_ingestor.rb
  app/services/help_scout/tag_diff_engine.rb

Libraries:
  lib/help_scout/classification_prompt.rb
  lib/help_scout/tag_constants.rb

Models:
  app/models/help_scout_webhook_delivery.rb
  app/models/help_scout_conversation_tag_state.rb
  app/models/help_scout_tagging_run.rb (optional)

Jobs:
  app/jobs/help_scout_categorize_conversation_job.rb
```

### Key Constants

```ruby
# Priority tags (exactly one required)
PRIORITY_TAGS = [
  "priority 1 current / impending legal crisis",
  "priority 2 current / impending poor experience",
  "priority 3 gating incorporation",
  "priority 4 attorney pre-sales",
  "priority 5 incorporation pre-sales",
  "priority 6 gating general document set",
  "priority 7 existing corporation pre-sales",
  "priority 8 general",
  "priority 9 courtesy mistake/change assistance",
  "priority 10 poor fit pre-sales",
  "priority 11 courtesy assistance",
  "priority 12 least urgent"
].freeze

# Enhancer tags (zero or more)
ENHANCER_TAGS = [
  "priority enhancer time sensitive",
  "priority enhancer customer worried",
  "priority enhancer vip",
  "priority enhancer attorney involved",
  "priority enhancer super quick",
  "priority enhancer accelerator on thread",
  "priority enhancer multiple emails",
  "priority enhancer canned response",
  "priority enhancer request info",
  "priority enhancer 1+ day old"
].freeze

# All managed tags
MANAGED_TAGS = (PRIORITY_TAGS + ENHANCER_TAGS).freeze

# Default fallback
DEFAULT_PRIORITY_TAG = "priority 8 general"
```

### API Endpoints Summary

| Method | Endpoint | Purpose |
|--------|----------|---------|
| POST | `/v2/oauth2/token` | Get access token |
| GET | `/v2/conversations/{id}?embed=threads` | Fetch conversation with threads |
| PUT | `/v2/conversations/{id}/tags` | Update tags (full replacement) |

### Webhook Events

| Event | When Fired |
|-------|------------|
| `convo.created` | New conversation created |
| `convo.customer.reply.created` | Customer sends a message |
| `convo.agent.reply.created` | Agent sends a reply |

### Environment Variables

| Variable | Purpose |
|----------|---------|
| `HELPSCOUT_APP_ID` | OAuth client ID |
| `HELPSCOUT_APP_SECRET` | OAuth client secret |
| `HELPSCOUT_WEBHOOK_SECRET` | Webhook signature verification |
| `OPENAI_API_KEY` | LLM API key |
| `LLM_MODEL` | e.g., gpt-4o-mini / gpt-4o |
| `HELPSCOUT_TAGGER_ENABLED` | Kill switch |
| `HELPSCOUT_TAGGER_DRY_RUN` | Compute diff but do not write tags |
