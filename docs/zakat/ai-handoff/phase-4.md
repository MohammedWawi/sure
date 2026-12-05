# Phase 4 handoff: assessment

Read [phase-2.md](phase-2.md) and [phase-3.md](phase-3.md) first.

## What Phase 4 added

```ruby
result = Current.family.zakat_assessment(as_of: Date.current, user: Current.user)
result.status        # :not_set_up, :missing_price, :invalid_price, :below_nisab, :hawl_incomplete or :due
result.due           # Money, or nil without a usable price
result.amount_if_due # projection if the year ended today
result.steps         # Zakat::Step list for the "How we calculated" panel
```

| File | Purpose |
| --- | --- |
| `app/models/zakat/assessment.rb` | `Zakat::Assessment.new(family, as_of:, **options).result` returns a frozen `Result` (Data). It runs profile → Zakat year → `WealthSeries` → `NisabLookup#price_series` → `HawlTracker` → `Calculator` on `as_of`. |
| `app/models/family/zakat_assessable.rb` | `Family#zakat_assessment(as_of:, user:)` reads `user.zakat_options` (defaults when `user` is nil) and caches the result. `zakat_assessment_cache_key` uses `build_cache_key(..., invalidate_on_data_updates: true)` and a digest of the profile, account settings, metal prices and payments. |
| `app/models/zakat/monthly_breakdown.rb` | `result.months`: one `Row` per month-end of the Zakat year up to `as_of`. Each row has net, nisab, `above_nisab`, `zakat_if_due_today`, `monthly_set_aside` (÷ 12) and `reason` (`:below_nisab` or `:missing_price`). |
| `app/models/zakat/hawl_tracker.rb` | New `anniversary:` option. A hawl that starts on one of the family's anniversaries counts its years from that date, so a solar 29 February anniversary is assessed on 29 February in leap years. |

`Result` fields:
- dates: `as_of`, `anniversary_date`, `year_start`, `due_date`, `hawl` (`days_left` is a helper)
- amounts: `net`, `nisab`, `price_per_gram`, `price_problem_on`, `amount_if_due`, `due`, `paid`, `remaining`
- the rest: `status`, `currency`, `options`, `lines`, `steps`, `events`, `warnings`, `needs_review`, `months`

Helpers: `set_up?`, `due?`, `price_problem?`, `days_left`.

## How the Zakat year works

- `due_date` is the next anniversary of `profile.anniversary_date` on or after `as_of`, in the
  user's calendar. `year_start` is the anniversary before it.
- Wealth is read from `year_start` to `as_of`. On the anniversary itself the status can be `:due`.
  From the next day the next year starts, as a projection. To show last year's due amount and
  payments, call `zakat_assessment(as_of: result.year_start)`.
- If the hawl in force started after `year_start`, a `:hawl_started_after_anniversary` warning is
  added. This happens after a Majority break, or when nisab was first reached mid-year. Nothing is
  due on that anniversary.
- A price problem anywhere in the year withholds the result. The tracker is checked before the
  calculator, and `price_problem_on` names the first bad day.
- `paid` is the sum of `zakat_payments.for_hawl(due_date)`, converted. If it can't be converted,
  it is nil and a `:payments_not_converted` warning is added.
- `needs_review` lists active accounts whose automatic treatment the user should confirm (Other
  assets, rental property).

## Tests

```bash
docker exec -w /workspace sure-main_devcontainer-app-1 bash -lc 'bin/rails test test/models/zakat/assessment_test.rb test/models/zakat/live_data_test.rb'
```

- `assessment_test.rb` covers:
  - due on the anniversary, and the projection during the year
  - the next year starting the day after the anniversary
  - payments
  - not set up, and missing prices
  - silver, Majority vs Ḥanafī, and below nisab
  - solar, including 29 February
  - debts and needs-review accounts
  - the monthly rows (12 rows, a month below nisab shows 0 with its reason)
  - user options and cache keys
- `live_data_test.rb` (plan 4.2):
  - A backdated transaction, an edit, a delete and a `TransactionImport` each change the result
    after `Balance::Materializer` runs, as a sync does.
  - A cached result is replaced once `latest_sync_completed_at` moves.

## Gotchas

- Test env uses `:null_store`; the cache test swaps in a `MemoryStore`.
- A cached `Result` is a plain Data object (Money, Lines, Steps, Hawl), so it marshals. Keep it free
  of ActiveRecord objects.
- The Phase 2 migrations still need `bin/rails db:migrate` on the dev database, run by the user.

## Next: Phase 5 (UI)

Plan 5.1–5.4:
- A preview-gated `ZakatController#show`. A `:not_set_up` result shows the setup screen.
- A "How we calculated" panel built from `lines`, `steps` and `warnings`.
- A profile, price and account-treatment form.
- A monthly chart from `months`.

Use `t()` and `DS::*` components throughout.
