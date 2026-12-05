# Phase 6 handoff: integration and submission

Read [phase-5.md](phase-5.md) first. Phase 6 adds nothing to the engine; it proves the whole flow,
builds a demo family and serves the rules inside the app.

## What Phase 6 added

| Piece | Where | Notes |
| --- | --- | --- |
| End-to-end browser test (6.1) | `test/system/zakat_flow_test.rb` | Turns Zakat on, sets the anniversary, enters a gold price by hand (the exchange rate provider is stubbed to nil, so nothing is fetched), sees $300 projected on $12,000, adds a $4,000 deposit dated 100 days ago through the New transaction form, clicks Sync on the accounts page, runs the queued jobs with `perform_enqueued_jobs`, and sees $400 on $16,000. |
| Demo family (6.2) | `app/models/demo/zakat_family_generator.rb`, `lib/tasks/zakat.rake` | `bin/rails zakat:demo` (or `ZAKAT_DEMO_EMAIL=you@example.com bin/rails zakat:demo`). It writes no shared market data: its two funds are offline securities unique to the family, with their own monthly prices, and the Euro account converts only at EUR/USD rates Sure has already stored, even with a rate provider set up (importing rates is left to account syncs); without one, the page warns the rate is missing. The whole run is one transaction, so a failed run keeps nothing and the same email can be used again. Accounts: Everyday Checking, High-Yield Savings, Euro Savings (EUR), Brokerage (demo stock fund), 401(k) (demo bond fund, 60% accessible), Family Home, Home Mortgage (fixed, so the twelve-month rule applies) and Rewards Credit Card, with two years of entries. The anniversary is 45 days from today, so the page opens on a projection. |
| Rules in the app (6.3) | `ZakatController#rules`, `GET /zakat/rules`, `app/views/zakat/rules.html.erb` | Renders `docs/zakat/RULES.md` with Redcarpet `with_toc_data`, whose header ids equal the anchors in `Zakat::Rules::RULE_SECTIONS`. Every rule pill on the Zakat page is a link to its section, and the disclaimer links to the whole document. |
| Submission notes | [`../SUBMISSION.md`](../SUBMISSION.md) | What was built, how to run and test it, the stack of pull requests. |

`docs/zakat/RULES.md` "This release at a glance" now describes the page, the live-data guarantee and
the demo family.

## Tests

```bash
docker exec -w /workspace sure-main_devcontainer-app-1 bash -lc 'bin/rails test test/models/demo/zakat_family_generator_test.rb test/controllers/zakat_controller_test.rb'
docker exec -w /workspace sure-main_devcontainer-app-1 bash -lc 'bin/rails test test/system/zakat_flow_test.rb'
```

- The generator test checks that every rule has an account to apply to: the EUR account converts,
  the brokerage splits into cash and holdings, the mortgage counts twelve payments, the 401(k) is
  retirement, the card is a deduction and the home is left out. It also invokes the rake task.
- The controller test checks the rules page has an element for every anchor in `RULE_SECTIONS`,
  that the pills link there, and that the page sits behind the preview gate.

## Gotchas

- System tests stub `Security.provider` and `ExchangeRate.provider` to nil so a sync never reaches
  the network, and the page never tries to fetch a metal price.
- The demo user is the family's only admin and owns every account, so the Phase 5 permission
  checks let them change every treatment and the family settings. The flow test uses `families(:empty)` and its own account, so fixture balances don't
  muddy the figures.
- The New transaction form's description is a `hotwire_combobox`. It copies typed text into the
  `entry[name]` field the form sends only after its debounced search runs, and leaving the box
  sooner clears it. The flow test waits for `#entry_name-hw-hidden-field` to hold the text before
  it submits.
- Each Zakat choice on Preferences saves the form and reloads the page. `zakat_settings_test.rb`
  waits for the server-drawn basis text of each choice before making the next one; choosing during
  the reload could be lost.
- A family sync fans out to account syncs as further jobs; `perform_enqueued_jobs` without a block
  keeps running until the queue is empty, which is what the flow test relies on.
- `zakat:demo` always adds a new family. Run it with a different `ZAKAT_DEMO_EMAIL` to add another.
- Exchange rates and security prices are shared by every family. The demo must never write them:
  a rate it wrote would change how every other family's amounts convert on that date.
  It does not import rates either, even from a configured provider: an import runs outside the
  demo's transaction, so even a failed run would keep it. `zakat_family_generator_test.rb` checks,
  with a provider set up, that after a successful and a failed run another family's €100 is still
  $120 and the stored rates are unchanged, and that existing price histories are unchanged.
- The Phase 2 migrations must be applied (`bin/rails db:migrate`) before `zakat:demo` or the page
  will work on a development database.

## What is left

Everything in the plan is built. Known limits are in RULES.md under "Not supported" and "Future
work": a madhhab preset, the Shāfiʿī debt view, a dedicated metals price source for setups whose
exchange rate provider has no XAU or XAG, and per-person Zakat.
