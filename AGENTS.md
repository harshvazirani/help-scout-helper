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

Comments and Documentation:
- **Explain non-obvious choices**: Add comments for configuration values that aren't self-explanatory (e.g., why a specific timeout, temperature, or model was chosen)
- **Avoid obvious comments**: Don't comment what the code clearly shows
- **Focus on "why" not "what"**: Comments should explain business logic, not restate the code

Common Anti-Patterns to Avoid:
- ❌ Extracting `configure_foo` and `configure_bar` methods that are only called once
- ❌ Creating `log_info`, `log_error` wrapper methods around `Rails.logger` without clear benefit
- ❌ Splitting a 10-line method into 3 methods of 3 lines each "for readability"
- ❌ Adding `def connection; @connection ||= @factory ? @factory.build : default; end` when factory is always present
- ❌ Re-exporting constants or classes "for backward compatibility" when there's no existing code using them
- ❌ Storing module references as instance variables: `@constants = MyModule::Constants`
- ❌ Creating facade methods that just pass all parameters through: `def list(a:, b:, c:, d:, e:); client.list(a, b, c, d, e); end`
- ❌ Implementing every API parameter as a method parameter when only 1-2 are actually used

Good Patterns (When to Abstract):
- ✅ Extract methods when the same complex logic appears in 3+ places
- ✅ Create helper methods when they meaningfully improve test clarity
- ✅ Add parameters when there's a proven production use case (not speculation)
- ✅ Use constants for configuration that rarely changes
- ✅ Inline 2-5 lines of setup code directly in the method that uses it
- ✅ Accept injectable dependencies for testing (e.g., `connection_factory:`) but make them required, not optional
- ✅ Build focused APIs that expose only what the project actually needs

API Design Principles:
- **Avoid over-parameterization**: Don't add optional parameters "just in case"
- **YAGNI (You Aren't Gonna Need It)**: Only add parameters when there's a proven need
- **Use sensible defaults as constants**: If a value rarely changes, make it a constant
- **Injectable dependencies for testing only**: Accept collaborators (e.g., `connection_factory:`) for test doubles, not configuration
- **Question before adding parameters**: Ask "Will this actually be overridden in production?" If no, use a constant
- **Example**: Instead of `new(timeout: 10, retries: 3, interval: 0.5)`, use `TIMEOUT = 10` constants and `new()` with no parameters

Code Organization Principles:
- **Inline simple logic**: Don't extract 2-3 line methods unless there's clear reuse or complexity benefit
- **Avoid premature abstraction**: Extract methods only when there's proven duplication or complexity, not "just in case"
- **Question every layer of indirection**: Each method call, wrapper, or abstraction should justify its existence
- **Prefer straightforward over clever**: Inline configuration over extracted helper methods when the benefit is marginal
- **Don't store module references**: Modules don't need to be stored as instance variables (e.g., `@tag_constants = HelpScout::TagConstants`)
- **Remove defensive nil checks for required dependencies**: If a dependency is required, don't add `if @dependency` checks
- **No "backward compatibility" without a reason**: Don't add compatibility layers unless there's actual existing code to support
- **Avoid pass-through boilerplate**: Don't create methods with many parameters that just pass them to another method unless there's clear value
- **Build for actual needs, not API documentation**: Don't expose every possible API parameter as a method parameter just because the API supports it
- **Start minimal, expand when needed**: Implement only what the project needs now; add parameters/features when there's a real use case
- **DRY applies to meaningful duplication**: Don't extract just to avoid repeating 2-3 lines; DRY is about avoiding duplicated *logic*, not duplicated *lines*

Test Discipline
- Avoid dummy or low-value tests
- Do not write tests that only assert presence or non-nil results.
- Tests should verify meaningful behavior and outcomes.
- Avoid over-mocking
- Do not stub internal application logic.
- Mock only true external dependencies (APIs, webhooks, LLM calls).
- Large methods should be split into clearly named helpers.
 - **Fast test execution**: Use fast retry intervals (0.01s) in test helpers to avoid slow tests

Safe Fallbacks
When errors occur:
- Return a safe, conservative default state.
- Do not partially apply changes that could leave data inconsistent.

Errors should:
- Be logged with context
- Avoid leaking sensitive data
- Leave the system in a predictable state

Hash Key Conventions
- Normalize to symbol keys at entry points using `deep_symbolize_keys`
- Use `JSON.parse(json_string, symbolize_names: true)` when parsing JSON
- Use standard Ruby hash access: `hash[:key]`, `hash.dig(:nested, :key)`
- Do not create custom indifferent-access helpers (e.g., `fetch_value`)
- This enables `dig`, `[]`, and other standard hash methods throughout the codebase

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
- [ ] **No unnecessary parameters**: Classes should use constants for configuration, not optional parameters
- [ ] **No premature abstraction**: Only extract methods when there's clear benefit, not "just in case"
- [ ] **Inline simple logic**: Don't extract 2-3 line helper methods without clear justification
- [ ] **No defensive nil checks for required dependencies**: If it's required, don't add `if @dependency` checks
- [ ] **Explain non-obvious configuration**: Add comments for timeouts, temperatures, model choices, etc.
- [ ] Avoid obvious code comments but include ones that explain business logic
- [ ] External dependencies mocked; internal logic exercised
- [ ] Clean variable names and small, single purpose methods used
- [ ] Existing patterns followed (searched codebase first), Keep code DRY
- [ ] Risky behavior can be disabled or safely rolled back
- [ ] Errors handled with safe defaults and logging included
- [ ] Documentation updated only if necessary
- [ ] Changes are minimal and focused
- [ ] No unrelated files modified
- [ ] **Tests run quickly**: No slow retry delays in test suite

## Remember
- **Quality over speed** - take time to write clean, tested code
- **Patterns over innovation** - follow established codebase patterns, Keep code DRY
- **Tests over assumptions** - always verify code works with RSpec
