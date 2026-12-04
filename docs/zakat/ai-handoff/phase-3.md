# Phase 3 handoff: reading Sure's records

Read [phase-2.md](phase-2.md) first. It covers the engine (Phase 1) and the storage (Phase 2).

## What Phase 3 added

One class, `Zakat::WealthSeries` (`app/models/zakat/wealth_series.rb`). It turns a family's
`balances` rows into the daily net wealth the engine needs. Nothing new is stored and there are no
migrations.

```ruby
series = Zakat::WealthSeries.new(family, from: date_a, to: date_b) # profile: defaults to family.zakat_profile
series.on(date)        # Day(date, lines, net): lines are Zakat::Line, net is Money
series.by_date         # { date => { lines:, net: } }
series.net_by_date     # { date => Money }, pass as HawlTracker's wealth_by_date:
series.warnings        # [Warning(kind, account_id, account_name, date)], one per kind and account
```

How it reads the records:

| Step | Behaviour |
| --- | --- |
| Accounts | `family.accounts` with status `active`, classified by `Zakat::AccountClassifier`. `:exempt` results are dropped. |
| Balances | `end_balance`, `end_cash_balance` and `end_non_cash_balance`, only rows whose currency equals the account currency (as `Balance::ChartSeriesBuilder` does). Two queries: the rows in the range, plus the latest row before it per account (`DISTINCT ON`). |
| Missing days | The latest row on or before the day. Before an account's first row it adds nothing. |
| Assets | Investments with `investment_full` or `investment_partial`: two lines, cash at 100% (`note: :cash_part`, rule `:cash`) and holdings at the percent (`note: :holdings_part`, rule `:shares`). Everything else, retirement included: one line, whole balance × percent. A negative balance becomes a deduction. |
| Debts (R10) | `none`: no line. `full`: whole balance. `twelve_months` (default): short-term in full; long-term `min(balance, 12 × Loan#monthly_payment)` with `note: :twelve_months_of_payments`. If the payment is unknown: whole balance, `note: :full_balance` and a `:unknown_monthly_payment` warning. |
| Currency | Each day uses the latest stored `exchange_rates` row on or before that day with a rate above 0. If there is none, the account is left out of that day and a `:missing_exchange_rate` warning is added. Rates are never fetched from a provider here. |

## Decisions

- Only stored rates are read (no `ExchangeRate.find_or_fetch_rate`). A year of days would otherwise
  mean a provider call per missing day. Sure's sync already stores rates for the currencies in use.
- A missing rate drops the account for that day rather than guessing, matching how a missing
  metal price withholds the estimate.
- Draft and disabled accounts are left out, not only disabled ones.
- Lines carry `source: account.id`, so the "How we calculated" panel can link back to the account.

## How to test

```bash
docker exec -w /workspace sure-main_devcontainer-app-1 bash -lc 'bin/rails test test/models/zakat/wealth_series_test.rb'
```

The tests use `families(:empty)` so fixture balances do not add up into the totals. Balances are
created with `start_cash_balance` and `start_non_cash_balance`, because `end_*` are generated
columns: setting only `balance:` leaves `end_balance` at 0.

## Gotchas

- `Loan#monthly_payment` is nil unless the loan has a fixed `rate_type`, `term_months` and
  `interest_rate`. It is in the account's currency and is converted with the same day's rate.
- Liability balances are stored positive in `balances`, so a positive `end_balance` on a debt
  account is the amount owed.
- `warnings` builds the series first, so it is safe to call before `on`.
- The Phase 2 migrations are still not run on the dev database. The user runs
  `bin/rails db:migrate`.

## Next: Phase 4

Build `Family#zakat_assessment(as_of:, user:)`:

1. Read `user.zakat_options` and the family profile.
2. Build the series from at least one hawl before `as_of`. Get prices from
   `Zakat::NisabLookup#price_series` for the chosen metal.
3. Run `Zakat::HawlTracker`, then `Zakat::Calculator` with `series.on(as_of).lines` and the
   current hawl.
4. Pass on `series.warnings` and the account classifier's `needs_review` flags, and subtract
   nothing for `ZakatPayment` (R12). Show payments against the hawl's due date.
