# Phase 5 handoff: the Zakat page

Read [phase-4.md](phase-4.md) first. Phase 5 is UI only: it renders `Current.family.zakat_assessment`
and edits the Phase 2 tables.

## What Phase 5 added

| Piece | Where | Notes |
| --- | --- | --- |
| Page | `ZakatController#show`, `GET /zakat` (`zakat_path`) | `before_action :require_preview_features!`. Users who haven't turned on Show Zakat get a `DS::EmptyState` linking to Preferences. |
| Nav entry | `ApplicationHelper#zakat_nav_item`, in `layouts/application.html.erb` | Uses `preview_gated_nav_item`, and only appears when `Current.user.zakat_enabled?`. Icon `hand-coins`. |
| Summary (5.1) | `zakat/_summary` | Amount due or projected, Zakat year, net wealth, nisab, hawl, paid and remaining (when due), the user's three choices with a link to Preferences, and warnings. `:not_set_up` and price problems render a `DS::Alert`. |
| How we calculated (5.2) | `zakat/_calculation` | `DS::Table` of `result.lines` with rule pills (`Zakat::Rules.rule_id`), then the calculator steps as a numbered list. |
| Account treatments (5.3) | `zakat/_accounts`, `ZakatAccountSettingsController#update`, `PATCH /zakat/account_settings/:account_id` | One auto-submitting form per active account. "auto" is labelled with the treatment it resolves to. A percentage field appears for `investment_partial` and `retirement_accessible`. A blank percentage means the default, 100%. Accounts to confirm get an amber pill. |
| Family settings (5.3) | `zakat/_profile_form`, `ZakatProfilesController#update`, `PATCH /zakat/profile` | Anniversary, jewellery rule, debt rule. The profile is created if missing. The year, method and metal stay in Preferences. |
| Metal prices (5.3) | `zakat/_prices`, `ZakatMetalPricesController#create/destroy`, `/zakat/metal_prices` | Manual prices with `money_field`, and the latest 10 with delete. |
| Monthly chart (5.4) | `zakat/_months` | Reuses the `multi-series-chart` Stimulus controller with two lines, net wealth (`--color-success`) and nisab (`--color-warning`). A `DS::Table` below gives the same numbers for keyboard and screen-reader users. |

`Zakat::Assessment::Result` gained `accounts` (`AccountTreatment` rows), which feeds the treatment
table. `ZakatHelper` holds the presentation logic: treatment options, labels, rule pills and chart
data. Strings are in `config/locales/views/zakat/en.yml`.

All writes go through `Current.family`, so another family's account or price returns 404.

## Tests

- `test/controllers/zakat_controller_test.rb`:
  - The preview gate redirects users without preview access.
  - Users with Zakat off are sent to Preferences.
  - A family with no profile or no anniversary sees the setup form.
  - The full page renders, and a missing price is named.
  - The nav entry follows the gate.
- `test/controllers/zakat_{profiles,metal_prices,account_settings}_controller_test.rb`:
  - updates, and invalid values
  - the preview gate
  - another family's records
- `test/system/zakat_page_test.rb` runs in a real browser:
  - Change an account's treatment.
  - Set the anniversary, then add a gold price and see the estimate appear.

```bash
docker exec -w /workspace sure-main_devcontainer-app-1 bash -lc 'bin/rails test test/controllers/zakat*_test.rb test/system/zakat_page_test.rb'
```

## Gotchas

- The fixture balances only set `balance`, so `end_balance` is 0 and the fixture family shows
  $0 net wealth. Real synced accounts and `families(:empty)` tests with `start_cash_balance` show
  real figures.
- The month table scrolls sideways when both sidebars are open, as `DS::Table` does.
- The rule pills show the rule ID (R1–R12) without a link, because RULES.md isn't served by the
  app.

## Next: Phase 6 (integration)

Plan 6.1 is an end-to-end system test:

1. Turn preview on.
2. Set up the profile.
3. Enter a gold price.
4. See the amount.
5. Add a backdated deposit and sync.
6. See the amount change.

After that, demo data (see `docs/zakat/DEMO.md` on `feature/zakat`) and the submission write-up.
