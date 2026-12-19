# Zakat business rules

Sure works out each member's Zakat from the history it already keeps. This
page lists the business rules and where each one is applied. Keep it in step
with the code.

## How it runs

Adding, editing, deleting or importing transactions, and deleting an account,
already queue an account or family sync in Sure; Zakat follows from that
sync's post-sync step.

```
account sync ─┐
family sync  ─┼─> Family#evaluate_zakat_later ─> ZakatEvaluationJob (one per member, folded while queued)
setting/choice┘                                    │
daily 04:30 ──> ZakatDailyEvaluationJob ───────────┘
                                                   v
                                    Zakat::Evaluator#evaluate!(import: true)
                                      Zakat::AccountBoard which accounts count, and each one's share
                                      Zakat::MarketData   imports prices and rates for the counted history
                                      Zakat::WealthSeries net zakatable wealth for each day
                                      Zakat::NisabSeries  nisab for each day
                                      Zakat::Calculation  runs HawlTracker once for hawls and monthly estimates
                                                   v
                                    ZakatEvaluation.replace_for! saves the result and ZakatHawl rows
                                    read by /zakat and Reports
```

Only the final write locks the member. The calculation date and job start
time prevent older work from replacing a newer result. While the saved
date or choices are out of date, both views label the previous calculation.

The daily `MarketDataImporter` also brings in the latest gold and silver
prices for the nisab metals that members chose.

## Settings (Settings > Zakat, per member)

| Setting | Choices | Default |
|---|---|---|
| Nisab metal | gold 85 g, silver 595 g | gold |
| Year | lunar (354 days, 2.5%), solar (one calendar year, 2.577%) | lunar |
| Hawl continuity | continuous, start and end only | continuous |
| Zakat is due on | wealth on the completion day, lowest wealth during the hawl | completion day |
| Calculation currency | any currency | the family's currency |
| Shared accounts | owner plus members who include it in their finances, owner plus every member it is shared with | finance members |
| Accounts | counted or not, and a percentage, for each asset; deducted or not for each liability | see BR17 |

Results are on a separate page, `/zakat`, and in a Zakat section of Reports.
The page also charts an estimate for each of the last 12 months: the Zakat
that would be due if a hawl completed at the month's end (zero below nisab),
stored with the evaluation (`ZakatEvaluation#months`). For the minimum
basis, each estimate uses the lowest wealth in that hawl through that day.
On a completion day the estimate uses the hawl ending that day. Unknown
days have no estimate. Gaps in the data are listed in one collapsed panel.

## Rules

| # | Rule | Where |
|---|---|---|
| BR1 | Eligibility is checked at the end of each day and after every transaction or account change. | `ZakatDailyEvaluationJob` (config/schedule.yml), `Family::Syncer` and `Account::Syncer#perform_post_sync` (an account deletion syncs the family), `ZakatSetting` and `ZakatAccountChoice` `after_commit` |
| BR2 | Each member is assessed on their own. | One `ZakatSetting`, `ZakatEvaluation` and set of choices per user (`User::ZakatPayer`) |
| BR3 | A hawl starts when wealth reaches nisab, for the metal the member chose. | `Zakat::HawlTracker`, `Zakat::NisabSeries`, `ZakatSetting#nisab_grams` |
| BR4 | The hawl lasts a lunar or a solar year. | `Zakat.hawl_end` |
| BR5 | With continuity, wealth must stay at or above nisab every day of the hawl. | `Zakat::HawlTracker` (`continuous`) |
| BR6 | Falling below nisab breaks the hawl, which starts again when wealth reaches nisab. | `Zakat::HawlTracker`, stop reason `below_nisab` |
| BR7 | The member chooses continuity, or checking only the start and the end. | `ZakatSetting#hawl_method`; `start_end` checks the last day (`below_nisab_at_end`) and breaks only when wealth runs out (`wealth_gone`) |
| BR8 | A change in nisab alone can start or break a hawl. | Nisab is worked out for every day from that day's metal price, so a price change is enough |
| BR9 | A hawl can complete on a day with no transaction. | Every calendar day is walked; the daily job recalculates |
| BR10 | When a hawl completes and wealth is still at or above nisab, the next starts that day. | `Zakat::HawlTracker` |
| BR11 | Existing records are used; nothing is entered twice. | Daily `Balance` rows, `Transfer`, `ExchangeRate`, `MetalPrice` from the provider |
| BR12 | Every result is traceable. | `ZakatHawl` keeps the start, end or break date, the reason, the wealth and nisab at the start and at the break, and the lowest wealth; `ZakatEvaluation` keeps the settings used, each account's part and the disclosures |
| BR13 | All of a member's eligible accounts count together. | `Zakat::AccountBoard` and `Zakat::WealthSeries` |
| BR14 | A shared account is split equally between its owners. | `Zakat::AccountBoard::Entry#share` and the ownership setting |
| BR15 | Everything is converted into one calculation currency. | `ZakatSetting#calculation_currency` |
| BR16 | Each day uses the rate for that day: the latest stored rate on or before it. | `Zakat::RateTable` |
| BR17 | Each account has a Zakat treatment. | `ZakatAccountChoice` (counted, percent); without one, cash, investments and crypto count in full, cards and other liabilities are deducted, and property, vehicles, other assets and loans are left out |
| BR18 | Non-zakatable assets are left out. | Accounts in the Not counted column, or counted at 0% |
| BR19 | Debts are deducted as the member chooses. | The Deducted and Not deducted columns |
| BR20 | Transfers between the member's own accounts don't change their wealth. | `Zakat::WealthSeries#in_transit_adjustments` applies each day's rate to confirmed transfers between counted accounts until settlement |
| BR21 | When a hawl completes, Zakat is 2.5% of net zakatable wealth (2.577% for a solar year). | `Zakat::RATES`, `ZakatSetting#rate`, `ZakatSetting#zakat_base` |
| BR22 | Missing history is disclosed, never counted as zero. | A counted account with no balances makes wealth unknown. A missing rate or price also stops a running hawl (`missing_data`). Later opening balances, missing rates, missing prices and stale prices are disclosed separately. |

## Regression tests

Run the calculation, settings, job and page checks using Rails' test database.

```sh
bin/rails test test/models/zakat test/models/zakat_setting_test.rb test/models/family/zakat_evaluable_test.rb test/controllers/zakat_controller_test.rb test/controllers/settings/zakat*_test.rb test/jobs/zakat*_test.rb
bin/rails test test/controllers/reports_controller_test.rb -n /Zakat/
```

## Prices

Gold and silver prices come from Yahoo Finance (`GC=F`, `SI=F`, US dollars
per troy ounce), stored per gram in `metal_prices` and shared by every family
like exchange rates. Nobody types a price in. When the provider fails, the
failure is recorded with `DebugLogEntry` and the missing days are disclosed.
No price older than the provider keeps (ten years for Yahoo Finance) is asked
for; days before that have no price and are disclosed.

## Demo data

`Demo::Generator#generate_default_data!` turns Zakat on for both members.
The partner co-owns the joint checking account and a card and uses the silver
nisab and a solar year. The demo fetches metal prices but never writes
exchange rates, since that table is shared by every family.
