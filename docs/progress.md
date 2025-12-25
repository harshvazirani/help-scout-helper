# Help Scout Helper — Implementation Progress

**8-Day Implementation Schedule**

---

## Overview

| Day | Focus | Status |
|-----|-------|--------|
| 1 | OpenAI Integration + Dummy Conversation | ✅ Complete |
| 2 | Help Scout Account Setup + API Client | ⬜ Not Started |
| 3 | Webhook Endpoint + Signature Verification | ⬜ Not Started |
| 4 | Tag Diff Engine + Allowlist Enforcement | ⬜ Not Started |
| 5 | Background Job + Idempotency | ⬜ Not Started |
| 6 | End-to-End Integration + Error Handling | ⬜ Not Started |
| 7 | Testing + Dry-Run Mode | ⬜ Not Started |
| 8 | Polish + Canary Rollout Prep | ⬜ Not Started |

---

## Day 1: OpenAI Integration + Dummy Conversation

**Goal:** Set up LLM integration and validate the classification prompt with hardcoded conversation data.

### Tasks

- [x] Add `ruby-openai` gem to Gemfile
- [x] Create `app/services/ai/agents/open_ai_chat_agent.rb`
  - Wraps the OpenAI SDK with sane defaults (low temperature, json_object responses)
  - Raises explicit errors on API/network failures or empty responses
- [x] Create `app/services/help_scout/conversation_classifier.rb`
  - Builds prompts, calls the OpenAI agent, and parses responses end-to-end
  - Applies strict tag allowlists + deterministic enhancer filtering
  - Returns safe defaults on LLM/API errors (no exceptions raised)
- [x] Create `lib/help_scout/classification_prompt.rb`
  - Encapsulates the system + user prompt templates with tag definitions and guidance
- [x] Create `lib/help_scout/tag_constants.rb`
  - Define `PRIORITY_TAGS` constant
  - Define `ENHANCER_TAGS` constant
  - Define `MANAGED_TAGS` constant
  - Define `DEFAULT_PRIORITY_TAG` constant
- [x] Write RSpec tests for:
  - `Ai::Agents::OpenAiChatAgent` (happy path, errors, timeouts, JSON support)
  - `HelpScout::ConversationClassifier` (LLM mocks, parsing edge cases, fallback logic)
  - `HelpScout::TagConstants` (canonicalization + normalization helpers)
- [x] Test with dummy conversation fixture
  - Create `spec/fixtures/conversations/sample_conversation.json`
  - Run classification and verify output

### Deliverables

- Working OpenAI integration that classifies a hardcoded conversation
- Validated prompt producing correct JSON output
- All unit tests passing

### Notes

```
No Help Scout account yet — using hardcoded conversation data.
```

---

## Day 2: Help Scout Account Setup + API Client

**Goal:** Set up Help Scout trial account and implement API client with OAuth2 authentication.

### Tasks

- [ ] Set up Help Scout free trial account
- [ ] Create OAuth2 app in Help Scout (client credentials flow)
- [ ] Note down App ID and App Secret
- [ ] Create `.env.example` with required variables:
  ```
  HELPSCOUT_APP_ID=
  HELPSCOUT_APP_SECRET=
  HELPSCOUT_WEBHOOK_SECRET=
  OPENAI_API_KEY=
  LLM_MODEL=gpt-4o-mini
  HELPSCOUT_TAGGER_ENABLED=true
  HELPSCOUT_TAGGER_DRY_RUN=true
  ```
- [ ] Create `app/services/help_scout/token_provider.rb`
  - Implement OAuth2 client credentials flow
  - Cache token with expiry
  - Auto-refresh on 401
- [ ] Create `app/services/help_scout/api_client.rb`
  - Initialize with token provider
  - Implement `#get_conversation(conversation_id, embed: :threads)`
  - Implement `#update_tags(conversation_id, tags)`
  - Handle rate limiting (429 + `X-RateLimit-Retry-After`)
  - Handle merged conversations (301 redirect, 404 → lookup)
- [ ] Write RSpec tests for:
  - `HelpScout::TokenProvider` (WebMock token endpoint)
  - `HelpScout::ApiClient` (WebMock conversation + tags endpoints)
  - Rate limiting behavior
  - Merged conversation handling

### Deliverables

- Working Help Scout API client
- OAuth2 token management with caching
- All API client tests passing

### Notes

```
Create a test conversation in Help Scout for manual verification.
```

---

## Day 3: Webhook Endpoint + Signature Verification

**Goal:** Implement webhook controller with proper signature verification and minimal processing.

### Tasks

- [ ] Create `app/services/help_scout/signature_verifier.rb`
  - HMAC-SHA1 over raw request body
  - Base64 encode and compare to header
  - Use constant-time comparison (`ActiveSupport::SecurityUtils.secure_compare`)
- [ ] Create `app/controllers/webhooks/help_scout_controller.rb`
  - Read raw body bytes before parsing
  - Verify signature using `SignatureVerifier`
  - Extract `conversation_id` from payload
  - Extract event name from `X-HelpScout-Event` header
  - Return 401 if signature invalid
  - Return 204 on success (fast response)
- [ ] Add route: `POST /webhooks/help_scout`
- [ ] Create `app/models/help_scout_webhook_delivery.rb`
  - Migration with: conversation_id, event_name, received_at, signature_valid, status
  - Indexes on conversation_id and received_at
- [ ] Create `app/services/help_scout/webhook_ingestor.rb`
  - Orchestrate: verify → record → enqueue
  - Filter events (only process convo.created, convo.customer.reply.created, convo.agent.reply.created)
- [ ] Write RSpec tests for:
  - `HelpScout::SignatureVerifier` (valid, invalid, non-ASCII)
  - `Webhooks::HelpScoutController` (signature verification, event filtering, 204 response)

### Deliverables

- Webhook endpoint accepting Help Scout callbacks
- Signature verification working
- Webhook deliveries being recorded

### Notes

```
Configure webhook in Help Scout pointing to ngrok tunnel for testing.
```

---

## Day 4: Tag Diff Engine + Allowlist Enforcement

**Goal:** Implement tag diffing logic that preserves unmanaged tags and enforces strict allowlisting.

### Tasks

- [ ] Create `app/services/help_scout/tag_diff_engine.rb`
  - Input: current_tags, desired_priority_tag, desired_enhancers
  - Split current tags into managed vs unmanaged
  - Validate desired tags against allowlist
  - Compute final_tags = unmanaged + [priority] + enhancers
  - Case-insensitive comparison, canonical output
  - Enforce exactly one priority tag
- [ ] Add deterministic enhancer computation:
  - `priority enhancer 1+ day old`: if latest customer message > 24h old
  - `priority enhancer multiple emails`: if ≥ N customer messages since last agent reply
- [ ] Create helper methods for thread analysis:
  - `#latest_customer_message_at(threads)`
  - `#customer_messages_since_last_agent_reply(threads)`
- [ ] Write RSpec tests for:
  - Tag diffing (preserve unmanaged, add/remove managed)
  - Exactly one priority enforcement
  - Unknown tag rejection
  - Case normalization
  - Deterministic enhancer computation

### Deliverables

- Tag diff engine that correctly computes final tag list
- Deterministic enhancers based on thread timestamps
- Comprehensive test coverage for edge cases

### Notes

```
This is critical logic — test thoroughly.
```

---

## Day 5: Background Job + Idempotency

**Goal:** Implement the background job with proper idempotency using DB watermark.

### Tasks

- [ ] Create `app/models/help_scout_conversation_tag_state.rb`
  - Migration with: conversation_id (unique), last_processed_activity_at, last_applied_priority_tag, last_applied_enhancer_tags, last_run_status, last_error_code, last_error_at
- [ ] Create `app/jobs/help_scout_categorize_conversation_job.rb`
  - Fetch conversation with threads
  - Compute `current_activity_at` from threads
  - Check idempotency: if `current_activity_at <= last_processed_activity_at` → skip
  - Build prompt and call LLM
  - Parse and validate response
  - Apply deterministic enhancers
  - Compute final tags via TagDiffEngine
  - Update tags via ApiClient
  - Update watermark on success
- [ ] Add job enqueuing to webhook ingestor
- [ ] Implement retry logic:
  - Retry on Help Scout 429 (respect `X-RateLimit-Retry-After`)
  - Retry on transient 5xx
  - Retry on OpenAI timeouts
- [ ] Create `app/models/help_scout_tagging_run.rb` (optional)
  - Track each run for debugging
- [ ] Write RSpec tests for:
  - Job execution (mock API client + LLM)
  - Idempotency (same activity_at → no API calls)
  - Retry behavior

### Deliverables

- Working background job with idempotency
- Watermark-based deduplication
- Retry logic for transient failures

### Notes

```
Ensure job is enqueued quickly from webhook controller.
```

---

## Day 6: End-to-End Integration + Error Handling

**Goal:** Wire everything together and add robust error handling.

### Tasks

- [ ] Add kill switch support (`HELPSCOUT_TAGGER_ENABLED`)
- [ ] Add dry-run mode (`HELPSCOUT_TAGGER_DRY_RUN`)
  - Compute and log tag diff
  - Skip actual API update
- [ ] Implement merged conversation handling:
  - On 404 from update_tags, call get_conversation
  - If 301 with Location, retry with new ID
- [ ] Add structured logging:
  - conversation_id, event_name
  - tag diff (managed only)
  - status, duration
  - No PII or message bodies
- [ ] Add safe fallback behavior:
  - On LLM failure → `priority 8 general`, no enhancers
  - On API failure → retry or skip with logging
  - Never leave tags in partial state
- [ ] Manual end-to-end test:
  - Send test webhook via ngrok
  - Verify conversation tags updated in Help Scout
- [ ] Write integration test:
  - Mock Help Scout API + OpenAI
  - Simulate webhook → job → tag update

### Deliverables

- Full end-to-end flow working
- Kill switch and dry-run mode functional
- Robust error handling

### Notes

```
Test with real Help Scout conversation (dry-run mode first).
```

---

## Day 7: Testing + Dry-Run Mode

**Goal:** Comprehensive test coverage and dry-run validation.

### Tasks

- [ ] Ensure all unit tests passing
- [ ] Add missing edge case tests:
  - Empty thread list
  - Conversation with no tags
  - All tags are unmanaged
  - Multiple priority tags in current (pick lowest number)
  - LLM returns invalid JSON
  - LLM returns unknown tags
- [ ] Run full test suite: `bundle exec rspec`
- [ ] Enable dry-run in staging/development
- [ ] Monitor logs for several hours
- [ ] Verify tag diffs look correct without writing
- [ ] Document any prompt adjustments needed
- [ ] Review test coverage:
  - SignatureVerifier
  - ApiClient
  - TokenProvider
  - PromptBuilder
  - LlmResponseParser
  - TagDiffEngine
  - CategorizeConversationJob
  - HelpScoutController

### Deliverables

- All tests passing
- Dry-run mode validated with real traffic
- Confidence in classification accuracy

### Notes

```
Keep dry-run enabled until Day 8.
```

---

## Day 8: Polish + Canary Rollout Prep

**Goal:** Final polish and prepare for canary rollout.

### Tasks

- [ ] Review and clean up code
- [ ] Ensure no debugging artifacts left
- [ ] Update README with:
  - Setup instructions
  - Environment variables
  - How to run tests
  - How to enable/disable features
- [ ] Add basic metrics/observability:
  - Webhook deliveries received/verified/rejected
  - Jobs processed/skipped/failed
  - Tag updates success/failure
  - Fallback rate
- [ ] Configure canary rollout:
  - Add config for specific mailbox/folder filtering
  - Enable writes for one mailbox only
- [ ] Disable dry-run for canary mailbox
- [ ] Monitor canary for issues:
  - Check tag accuracy
  - Check for any errors
  - Verify rate limiting respected
- [ ] Document rollout steps for full enablement

### Deliverables

- Production-ready code
- Canary rollout enabled for one mailbox
- Monitoring in place

### Notes

```
Keep close eye on canary for first few hours.
```

---

## Daily Standup Template

```markdown
## Day X Standup

### Yesterday
- [ ] Task completed
- [ ] Task completed

### Today
- [ ] Task planned
- [ ] Task planned

### Blockers
- None / Description

### Notes
- Any observations
```

---

## Post-Implementation

After Day 8:

1. **Week 1:** Monitor canary, fix any issues
2. **Week 2:** Expand to additional mailboxes
3. **Week 3:** Full rollout
4. **Ongoing:** Iterate on prompts based on misclassifications

---

## Quick Reference

### Key Files to Create

| Day | Files |
|-----|-------|
| 1 | `llm/classifier.rb`, `help_scout/prompt_builder.rb`, `help_scout/llm_response_parser.rb`, `lib/help_scout/tag_constants.rb` |
| 2 | `help_scout/token_provider.rb`, `help_scout/api_client.rb` |
| 3 | `help_scout/signature_verifier.rb`, `webhooks/help_scout_controller.rb`, `help_scout_webhook_delivery.rb`, `help_scout/webhook_ingestor.rb` |
| 4 | `help_scout/tag_diff_engine.rb` |
| 5 | `help_scout_conversation_tag_state.rb`, `help_scout_categorize_conversation_job.rb`, `help_scout_tagging_run.rb` |
| 6 | Updates to existing files |
| 7 | Test files |
| 8 | README, config updates |

### Commands

```bash
# Run all tests
bundle exec rspec

# Run specific test file
bundle exec rspec spec/services/help_scout/tag_diff_engine_spec.rb

# Run with coverage
COVERAGE=true bundle exec rspec

# Start server for webhook testing
bin/rails server

# Ngrok for webhook testing
ngrok http 3000
```
