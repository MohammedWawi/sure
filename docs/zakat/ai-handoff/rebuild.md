# Zakat rebuild

The earlier phased Zakat implementation (Phases 0 to 7) was removed and
rebuilt on a current Sure. The rules are in [../RULES.md](../RULES.md).

## What it adds

- Per-member settings (`ZakatSetting`): nisab metal, lunar or solar year,
  hawl continuity, Zakat base, calculation currency, shared-account basis.
- Account treatment (`ZakatAccountChoice`), edited on Settings > Zakat in two
  columns per kind (drag and drop, Stimulus `zakat-board`).
- The calculation: `Zakat::Evaluator` builds `Zakat::AccountBoard`,
  `Zakat::WealthSeries`, `Zakat::NisabSeries` and `Zakat::HawlTracker`, and
  stores a `ZakatEvaluation` with its `ZakatHawl` rows, account lines,
  disclosures and a 12-month estimate.
- Gold and silver prices: the `metal_prices` provider concept (Yahoo Finance
  `GC=F`, `SI=F`), stored in `MetalPrice`, imported daily by
  `MarketDataImporter` and by each evaluation.
- When it runs: `ZakatEvaluationJob` after account and family syncs, on
  setting or choice changes, and `ZakatDailyEvaluationJob` at 04:30.
- Pages: `/zakat` (results), `/settings/zakat` (settings), a Zakat section in
  Reports, and the default demo family.

## Database

`20261205120000` creates the tables, `20261205140000` adds
`zakat_evaluations.months`, and `20261205150000` drops the earlier
implementation's tables (`zakat_profiles`, `zakat_account_settings`,
`zakat_metal_prices`, `zakat_payments`) where they exist.

## How to test

```bash
bin/rails test test/models/zakat test/models/metal_price test/controllers/zakat_controller_test.rb test/controllers/settings
bin/rails test test/system/zakat_settings_test.rb
```

After `bin/rails demo_data:default`, sign in as the demo admin and open
Zakat. Both demo members pay Zakat; the partner uses silver and a solar year.

## Gotchas

- Yahoo Finance keeps ten years of prices and rate-limits bursts. Older days
  are disclosed as missing; a failed day is fetched again on the next run.
- The demo never writes exchange rates: that table is shared by every family.
- The main navigation always links to Zakat; loading the member's setting
  there would cost every page a query.
