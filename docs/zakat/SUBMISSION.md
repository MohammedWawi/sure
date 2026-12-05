# Zakat in Sure: submission notes

Sure keeps a balance for every account for every day. This feature reads those balances and tells a
Muslim household how much Zakat is due, when, and why, following rules the user can see and choose.

## What it does

1. **Estimates Zakat from live data.** Net zakatable wealth is worked out for every day of the Zakat
   year from the family's own balances. Nothing is stored: add, edit, delete or import an entry, even
   a backdated one, and the result follows after the next sync.
2. **Follows the hawl day by day.** Because the data is daily, the Majority rule (wealth must stay
   at or above nisab every day) can be checked exactly, which a yearly calculator cannot do. The
   Ḥanafī rule is one click away.
3. **Explains itself.** The page shows every amount counted with the rule behind it, the numbered
   steps to the figure, and warnings when something is uncertain (no exchange rate, a loan with an
   unknown payment, a hawl that started after the anniversary). Every rule links to its section of
   the rules document, which is served inside the app.
4. **Respects differences of opinion.** The year (lunar or solar), hawl method (Majority or Ḥanafī),
   nisab metal (gold or silver), jewellery rule and debt rule are choices, each with its school or
   standard named. Nothing is shown to users who have not turned Zakat on.
5. **Fetches the prices it needs.** A missing gold or silver price for a day is fetched from Sure's
   exchange rate provider, converted from troy ounces to grams and saved, so it is asked for once.
   When the provider can't give it, the page says which price is missing and offers a retry.
6. **Follows Sure's account sharing.** Each member's estimate covers the accounts they may see. Only
   an account's owner or a full-control member changes how it counts, and only family admins
   change the family's Zakat settings.

## Where to look

| Need | Place |
| --- | --- |
| The rules and sources | [`RULES.md`](RULES.md), also at `/zakat/rules` in the app |
| The page | `/zakat` (Settings → Preferences → Preview features and Show Zakat must be on) |
| The engine | `app/models/zakat/` (`Rules`, `Nisab`, `HawlTracker`, `Calculator`, `WealthSeries`, `Assessment`, `MetalPriceFetcher`) |
| The storage | `ZakatProfile`, `ZakatAccountSetting`, `ZakatMetalPrice`, `ZakatPayment` |
| The entry point | `Family#zakat_assessment(as_of:, user:, fetch_prices:)` |
| Notes for the next developer or AI | [`ai-handoff/README.md`](ai-handoff/README.md) |

## Try it

```bash
bin/rails db:migrate
bin/rails zakat:demo
```

Sign in with the printed email and the demo password, then open **Zakat** in the sidebar. The demo
family has cash in two currencies, a brokerage account, a 401(k), a home with its mortgage and a
credit card, with an anniversary 45 days away. It writes no shared exchange rates or prices: the
Euro account converts only at EUR/USD rates Sure has already stored (it imports none, even with a
rate provider set up), so without them the page warns that the rate is missing.

## Test it

```bash
bin/rails test test/models/zakat test/models/family/zakat_assessable_test.rb test/models/demo/zakat_family_generator_test.rb test/controllers/zakat*_test.rb
bin/rails test test/system/zakat_flow_test.rb test/system/zakat_page_test.rb test/system/zakat_settings_test.rb
```

`zakat_flow_test.rb` is the end-to-end check: set up, enter a price, see the amount, add a backdated
deposit, sync, and see the amount change. It runs with no exchange rate provider, so the price is
entered by hand; fetching is covered by `metal_price_fetcher_test.rb` and the controller tests.

## How it was built

Six pull requests on the fork, one per phase of the plan, each with a handoff note for the next AI:

| Phase | What |
| --- | --- |
| 0 | The rules document, with sources |
| 1 | The engine: nisab, hawl tracking, calculator and explanations |
| 2 | Storage: profile, account treatments, metal prices, payments |
| 3 | Reading Sure's records: the daily wealth series |
| 4 | The assessment joining 1, 2 and 3, with the live-data tests |
| 5 | The page, with fetched metal prices and account permissions |
| 6 | The end-to-end test, the demo family and the in-app rules |

## Known limits

See "Not supported" and "Future work" in [`RULES.md`](RULES.md). The main ones: one Zakat payer per
family, metal prices only from an exchange rate provider that quotes XAU and XAG (the keyless default
does not), and no agricultural or livestock Zakat.
