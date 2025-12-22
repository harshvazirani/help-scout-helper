# Agents.md — Help Scout Helper (Clerky)

You are a coding agent working on Clerky’s “Help Scout Helper” service.

This repo should reflect Clerky engineering values:
- Correctness > Cleverness
- Clean code, strong tests, small PRs
- Clear written communication (PR descriptions + clear commit messages)
- Secure-by-default (secrets, webhooks, auth, logging hygiene)
- Production realism (idempotency, retries, observability, rate limits)
- Quality, Safety, and Discipline over speed (Non-Negotiable)
- Run tests before proposing or submitting changes. Do not suggest code changes unless relevant tests are passing locally. 
- Take time to write clean, correct, well-tested code. 
- **Rubyish code**: Leverage Rails 8.1 features and Ruby idioms
- Prefer safe, incremental improvements over fast hacks. Safety over features.
- Limit blast radius for new or risky behavior. Default to conservative behavior when uncertain.
- Search Before Building. Search the existing codebase first. Look for similar logic, patterns, or helpers before introducing new abstractions. Prefer extending existing patterns over creating new ones unless clearly justified.

## Testing expectations (non-negotiable)

Every meaningful change should include tests.

Minimum test suite to keep green:
- Unit tests for:
    - tag normalization + canonicalization
    - “diff” logic (add/remove priority/enhancers only; preserve other tags)
    - LLM response parsing + validation + fallback behavior
- Integration-ish tests (VCR or WebMock) for:
    - Help Scout API client: fetching conversation + updating tags
    - webhook controller: authentication + idempotency behavior
- Job tests:
    - retries and failure modes (LLM timeout, API 500, malformed JSON)

Prefer deterministic tests:
- Mock LLM calls and return fixture JSON.
- For Help Scout, prefer WebMock recorded fixtures (avoid brittle live tests).

---

## Implementation notes (Rails)

Preferred stack:
- Ruby on Rails (API-only acceptable)
- Sidekiq
- RSpec

Configuration:
- Use ENV vars for Help Scout credentials + webhook secret + LLM key.
- No secrets in git. Provide `.env.example`.

Method Scope:
 - Keep methods small 
 - Aim for methods under ~15 lines when reasonable.

Test Discipline
 - Avoid dummy or low-value tests 
 - Do not write tests that only assert presence or non-nil results. 
 - Tests should verify meaningful behavior and outcomes. 
 - Avoid over-mocking 
 - Do not stub internal application logic. 
 - Mock only true external dependencies (APIs, webhooks, LLM calls). 
 - Large methods should be split into clearly named helpers.

Safe Fallbacks
When errors occur:
 - Return a safe, conservative default state. 
 - Do not partially apply changes that could leave data inconsistent.

Errors should:
 - Be logged with context 
 - Avoid leaking sensitive data 
 - Leave the system in a predictable state

---

## PR style

- Keep PRs small and focused.
- Include:
    - what/why
    - approach and tradeoffs
    - how tested (commands + what cases)
- Add screenshots/log snippets only if helpful.
- Avoid drive-by refactors unless necessary.

---

## Deliverables checklist (rough order)

1) Boot Rails app + CI + basic README + env example
2) Help Scout API client: fetch conversation, list/update tags
3) Webhook endpoint + idempotency record
4) Tag diff engine (priority + enhancers)
5) LLM client + prompt + strict JSON parsing
6) Background job wiring + retries + logging
7) End-to-end test with mocked Help Scout + mocked LLM
8) Polish: metrics, rate-limits, redaction, admin debug endpoint

---


### Testing Best Practices
- **Test real scenarios**, not dummy checks
- **Stub only external dependencies** (APIs, external services)
- **Don't over-mock** internal application logic
- **Use FactoryBot** for test data creation
- **Follow AAA pattern**: Arrange, Act, Assert

---

## Documentation Guidelines

### When to Document
- **Major architectural changes**: Add to `docs/` folder
- **Complex business logic**: Inline comments explaining "why"
- **API changes**: Update existing API documentation
- **Migration procedures**: Document rollout steps

### When NOT to Document
- Simple method additions
- Standard CRUD operations
- Obvious code changes
- Temporary features

---

## When uncertain

Make a reasonable assumption, document it in code comments and PR description, and keep the design easy to adjust. Prioritize correctness, safety, and test coverage over shipping fast hacks.

---

### Database Best Practices
- **Use proper indexes** for all foreign keys and query columns
- **Avoid N+1 queries** - use includes/joins appropriately
- **Use strong_migrations** gem for safe schema changes
- **Consider connection pooling** impact for new queries

### Proper Error Handling
```ruby
def risky_operation
  begin
    perform_operation
  rescue SpecificError => e
    Honeybadger.notify(e, context: { user_id: @user.id, operation: 'risky_operation' })
    Rails.logger.error("Risky operation failed: #{e.message}")
    return default_safe_value
  end
end
```

---

## Final Checklist for AI Agents

Before submitting any code changes:

- [ ] RSpec tests written / updated and passing: `bundle exec rspec <filename>`
- [ ] No temporary or test files committed
- [ ] No low-value or dummy tests
- [ ] Avoid over engineering; Follow YAGNI and KISS
- [ ] Avoid obvious code comments but include ones that explain business logic
- [ ] External dependencies mocked; internal logic exercised
- [ ] Clean variable names and small, single purpose methods used
- [ ] Existing patterns followed (searched codebase first), Keep code DRY
- [ ] Risky behavior can be disabled or safely rolled back
- [ ] Errors handled with safe defaults and logging included
- [ ] Documentation updated only if necessary
- [ ] Changes are minimal and focused
- [ ] No unrelated files modified

## Remember
- **Quality over speed** - take time to write clean, tested code
- **Patterns over innovation** - follow established codebase patterns, Keep code DRY
- **Tests over assumptions** - always verify code works with RSpec
