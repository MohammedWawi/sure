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

The family's local date determines the last day checked, including when
a job runs across midnight in a different time zone. Only the final
write locks the member. The calculation date and job start
time prevent older work from replacing a newer result. The setting stores
when a calculation was requested and when the last failed attempt began.
Both views compare those times with the last successful calculation and
label any previous result. The Zakat page checks for updates for up to
two minutes. A failure stops the checks immediately and offers a retry.

The daily `MarketDataImporter` also brings in the latest gold and silver
prices for the nisab metals that members chose.

Sharing, removing a share or changing whether it counts in a member's
finances queues a refresh for enabled family members after commit.
Bulk sharing also refreshes the family if it inserted new shares.
Changing only the access permission leaves the split unchanged.

## Settings (Settings > Zakat, per member)

The read-only **Calculation rules** page at `/settings/zakat/rules` explains
the choices without enabling Zakat or requesting an evaluation.

| Setting | Choices | Default |
|---|---|---|
| Nisab metal | gold 85 g, silver 595 g | gold |
| Year | lunar (354 days, 2.5%), solar (one calendar year, 2.577%) | lunar |
| Hawl start | automatic from account history, or a chosen date to begin checking | automatic |
| Hawl continuity | continuous, start and end only | continuous |
| Zakat is due on | wealth on the completion day, lowest wealth during the hawl | completion day |
| Calculation currency | any currency | the family's currency |
| Shared accounts | owner plus members who include it in their finances, owner plus every member it is shared with | finance members |
| Accounts | counted or not, and a percentage, for each asset; deducted or not for each liability | see BR17 |

A blank `ZakatSetting#hawl_start_on` uses the full history. A chosen date
sets the first day Sure checks for eligibility. Balances carried forward
and transfers already in transit still count. Earlier hawls and monthly
estimates are left out of the result. Switching back to automatic restores
them from the original records.

The selected date must be today or earlier. If wealth is below nisab on
that date, the first qualifying day starts the hawl. In both start modes,
each asset or debt contributes from its first recorded balance. Missing
accounts are flagged and the estimate continues with available balances.
Adding an account does not reset a hawl unless the new total breaks the
selected continuity rule.

The start date and continuity method are saved together. In start-and-end
mode, a positive dip below nisab preserves the start date. The current
and monthly estimates are zero for that day. Reaching nisab again restores
the estimate using the selected base. The final day still has to qualify.
If it does, the next hawl starts that day. If it does not, a later qualifying
day starts the next hawl. With continuous checks, any dip ends the hawl.

For cash and savings, continuous checks reflect the general Maliki, Shafi‘i
and Hanbali view, and start and end checks reflect the Hanafi view. The
[school references](../../README.md#hawl-methods-and-sources) apply only to
continuity. They do not determine the other calculation settings.

Below a known nisab, start and end checks show a separate preview beside
the threshold. It assumes a hawl ends with wealth equal to that nisab,
using the rate and currency saved with the result. For a running hawl on
the minimum basis, the lowest balance so far still counts. This preview
does not change the current estimate, monthly figures or completed hawls.
Once wealth reaches nisab, the current estimate uses the actual balances.

Results appear on `/zakat` and in Reports. Completed estimates may include
amounts already paid. Sure does not track payments.
The page also charts an estimate for each of the last 12 months: the Zakat
that would be due if a hawl completed at the month's end (zero below nisab),
stored with the evaluation (`ZakatEvaluation#months`). For the minimum
basis, each estimate uses the lowest wealth in that hawl through that day.
On a completion day the estimate uses the hawl ending that day. Unknown
days have no estimate. Gaps in the data are listed in one collapsed panel.

The accounts footer shows the full balance of assets less debts, grouped
by account currency, before shares and Zakat percentages. It labels partial
totals when balances are missing. The Counted total uses the evaluation's
net zakatable wealth in the calculation currency, including adjustments for
confirmed transfers in transit. An unknown total stays unknown.

## Rules

| # | Rule | Where |
|---|---|---|
| BR1 | Eligibility is checked at the end of each day and after every transaction or account change. | `ZakatDailyEvaluationJob` (config/schedule.yml), `Family::Syncer` and `Account::Syncer#perform_post_sync` (an account deletion syncs the family), `ZakatSetting` and `ZakatAccountChoice` `after_commit` |
| BR2 | Each member is assessed on their own. | One `ZakatSetting`, `ZakatEvaluation` and set of choices per user (`User::ZakatPayer`) |
| BR3 | A hawl starts when wealth reaches nisab on or after the first day being checked. | `Zakat::WealthSeries#first_date`, `Zakat::HawlTracker`, `Zakat::NisabSeries`, `ZakatSetting#nisab_grams` |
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
| BR14 | A shared account is split equally using the current sharing rule across the selected history. Sure has no dated ownership percentages. | `Zakat::AccountBoard::Entry#share` and the ownership setting |
| BR15 | Everything is converted into one calculation currency. | `ZakatSetting#calculation_currency` |
| BR16 | Each day uses the rate for that day: the latest stored rate on or before it. | `Zakat::RateTable` |
| BR17 | Each account has a Zakat treatment. | `ZakatAccountChoice` (counted, percent); without one, cash, investments and crypto count in full, cards and other liabilities are deducted, and property, vehicles, other assets and loans are left out |
| BR18 | Non-zakatable assets are left out. | Accounts in the Not counted column, or counted at 0% |
| BR19 | Debts are deducted as the member chooses. | The Deducted and Not deducted columns |
| BR20 | Transfers between the member's own accounts don't change their wealth. | `Zakat::WealthSeries#in_transit_adjustments` applies each day's rate to confirmed transfers between counted accounts until settlement |
| BR21 | When a hawl completes, Zakat is 2.5% of net zakatable wealth (2.577% for a solar year). | `Zakat::RATES`, `ZakatSetting#rate`, `ZakatSetting#zakat_base` |
| BR22 | Missing history is disclosed, never counted as zero. | Estimates use available balances and flag incomplete history. With no balances, a missing required exchange rate or no usable metal price, the day remains unknown (`missing_data`). |

## Regression tests

Run the calculation, settings, job and page checks using Rails' test database.

```sh
bin/rails test test/models/zakat test/models/zakat_setting_test.rb test/models/family/zakat_evaluable_test.rb test/controllers/zakat_controller_test.rb test/controllers/settings/zakat*_test.rb test/jobs/zakat*_test.rb
bin/rails test test/controllers/reports_controller_test.rb -n /Zakat/
```

## Prices

Gold and silver prices come from Yahoo Finance futures (`GC=F`, `SI=F`).
Sure divides the USD quote per troy ounce by 31.1034768 and stores prices
per gram in `metal_prices`. On a first import or when extending history,
Sure looks back up to seven calendar days for an opening quote, within
the provider's history limit. It also requests gaps longer than the
carry window. Each day uses only a quote from that day or the previous
seven days. If none is available, nisab is unknown and a gap is disclosed.
No future price is used. A weekend can reuse Friday's close.
If a quote request fails,
Sure can still apply new settings when the stored series covers the start
and includes the previous weekday's close. The data gaps list shows the
quote date used. Otherwise the job keeps the last successful result and
reports a failed calculation. Technical details stay in the logs.
The provider supplies up to ten years of history. Earlier days without
prices appear as gaps in the calculation.

Each evaluation stores the source quote date (`metal_price_on`) alongside
the rate in its input snapshot. This date is independent of member
preferences. A later import cannot change the date shown for a saved
estimate. Older evaluations omit the date until recalculated.

## Demo data

`Demo::Generator#generate_default_data!` turns Zakat on for both members.
The partner co-owns the joint checking account and a card and uses the silver
nisab and a solar year. The demo fetches metal prices but never writes
exchange rates, since that table is shared by every family.
