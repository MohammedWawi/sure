# Zakat business rules

Sure works out each member's Zakat from the history it already keeps. This
page lists the business rules and where each one is applied. See the
[engineering decisions](IMPROVEMENTS.md) for the problems behind these rules.

## How it runs

Sure queues an account or family sync after changes to transactions or
account deletion. Successful account and family syncs refresh Zakat after
commit. Failed syncs do not request a new estimate. Manual and daily
recalculations remain independent of synchronization.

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

When an account is deleted, `Account` requests a family sync after commit.
Removing the account's Zakat choices in bulk skips their callbacks.
`Sync#perform_post_sync` requests evaluation only after a successful sync
commits. Family deletion skips this work. A financial reset suppresses the
per-account callbacks with `skip_family_sync_on_destroy` and schedules one
family sync afterward. See the [account tests](../../test/models/account_test.rb#L71).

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
Changing only the permission level leaves the split unchanged. Disabling
or reactivating an account and confirming or unlinking a transfer with
different posting dates also request a refresh.

Before displaying a saved result, both pages verify access to the accounts
behind its current lines, disclosures and historical totals. Losing access
hides the entire estimate, including cached report figures, while the worker
is pending or if it fails. Provider outages alone leave an authorized
previous estimate available with a warning.

## Settings (Settings > Zakat, per member)

The read-only **Calculation rules** page at `/settings/zakat/rules` explains
the choices without enabling Zakat or requesting an evaluation.

| Setting | Choices | Default |
|---|---|---|
| Nisab metal | gold 85 g, silver 595 g | gold |
| Year | lunar (tabular Hijri, 2.5%), solar (one calendar year, 2.577%) | lunar |
| Hawl start | automatic from account history, or a chosen date to begin checking | automatic |
| Hawl continuity | continuous, start and end only | continuous |
| Estimate based on | wealth on the completion day, lowest wealth during the hawl | completion day |
| Calculation currency | any currency | the family's currency |
| Shared accounts | owner plus members who include it in their finances, owner plus every member it is shared with | finance members |
| Accounts | counted or not, and a percentage, for each asset; deducted or not for each liability | see BR17 |

### Calendar and calculation basis

Lunar hawls use the [civil tabular calendar, scheme II](https://webspace.science.uu.nl/~gent0113/islam/islam_tabcal_variants.htm)
with a 16 July 622 Julian epoch. The anniversary falls on the same Hijri
month and day in the following year. The extra day in a 355-day year is
30 Dhu al-Hijjah. Its anniversary falls on 29 Dhu al-Hijjah in the following
common year. Both continuity methods check the anniversary before starting
the next hawl. Dates stay Gregorian in storage. Zakat and Reports show the current hawl's
start and expected completion in both calendars. Local moon
sightings may give a different date. Solar hawls retain the Gregorian
anniversary, including 28 February after a leap-day start.

Completion-day wealth is the default. The minimum option is a simplified
estimate based on the lowest combined wealth during the hawl. It does not
track individual assets' acquisition dates. Members should review which
debts and amounts are deductible under the guidance they follow.

### History and continuity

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
selected continuity rule. As in Sure's net-worth reports, balances stop on
the day an account is disabled (using the update timestamp if the cutoff
is missing). A disabled account can support an earlier hawl without
appearing in today's totals. Sure does not store previous disable/enable
intervals or historical ownership percentages. A future ownership model
could separate dated ownership shares from permission to view an account.

#### Shared account limits

Each member selects a sharing rule independently. Suppose an owner shares
$3,000 with two people. Only one includes it in their finances. If the
owner and the other person select everyone, each counts $1,000. If the
person who includes it selects finance members, they count $1,500.
The three estimates include $3,500 in total. Different choices can also
undercount the balance. Check that everyone uses the same basis before
combining estimates. Even an agreed equal split may differ from ownership.

#### When a transfer spans a gap in account history

Suppose $1,000 leaves one bank on Monday and reaches another on Wednesday.
The sending account is disabled on Tuesday. If the receiver already has a
recorded balance of zero and there are no other counted accounts, Tuesday's
total is $1,000 in transit. If the first receiving balance is Wednesday's
credit, Tuesday's total is unknown. The transfer confirms how much moved.
It cannot establish the rest of the member's wealth.

With either continuity method, unknown wealth stops a running hawl with
`missing_data`. This records a gap in the evidence. It does not establish
that wealth fell below nisab. Without an opening balance, a manual check
beginning on Tuesday can first establish wealth on Wednesday.

#### Continuity methods

The start date and continuity method are saved together. In start-and-end
mode, a positive dip below nisab preserves the start date. The current
and monthly estimates are zero for that day. Reaching nisab again restores
the estimate using the selected base. The final day still has to qualify.
If it does, the next hawl starts that day. If it does not, a later qualifying
day starts the next hawl. With continuous checks, a dip below nisab ends the hawl.

Both methods need known wealth every day and a known nisab at the start
and on the anniversary. Continuous tracking also needs nisab every day
in between. Under start and end checks, an intermediate day with missing
nisab preserves the hawl if wealth is positive. That balance still counts
toward the minimum. Zero or negative wealth ends the hawl. The current
and monthly estimates are unavailable on a day with unknown nisab.

#### Continuity references

For cash and savings, continuous checks reflect the general Maliki, Shafi‘i
and Hanbali view. Start and end checks reflect the Hanafi view.
[IslamOnline compares the schools and exceptions for trade goods (Arabic)](https://fiqh.islamonline.net/النصاب-أثناء-الحول/).
[SeekersGuidance discusses a balance falling to zero](https://seekersguidance.org/answers/hanafi-fiqh/zakat-how-to-calculate-who-to-give/).
[Zaytuna College's calculator](https://zakatcalculator.zaytuna.edu/) illustrates both approaches.
These references apply only to continuity. Members select the year, calculation
basis and accounts separately.

### Reading a saved estimate

Results appear on `/zakat` and in Reports. Completed estimates may include
amounts already paid. Sure does not track payments.
The page also charts an estimate for each of the last 12 months: the Zakat
that would be due if a hawl completed at the month's end (zero below nisab),
stored with the evaluation (`ZakatEvaluation#months`). For the minimum
basis, each estimate uses the lowest wealth in that hawl through that day.
On a completion day the estimate uses the hawl ending that day. Unknown
days have no estimate. Gaps in the data are listed in one collapsed panel.

Reports flags a hawl interrupted by missing data if the selected period
includes the interruption date or the scheduled completion date. The
warning can remain relevant after today's prices recover. Reports still
lists any verified completions for that period.

The accounts footer shows the full balance of assets less debts, grouped
by account currency, before shares and Zakat percentages. It labels partial
totals when balances are missing. The Counted total uses the evaluation's
net zakatable wealth in the calculation currency, including adjustments for
confirmed transfers in transit. An unknown total stays unknown.

## Rules

| # | Rule | Where |
|---|---|---|
| BR1 | Sure checks eligibility daily, after successful account or family syncs and when relevant settings, sharing or transfers change. | `ZakatDailyEvaluationJob` (config/schedule.yml), `Sync#perform_post_sync` after successful account or family sync, account sharing and transfer callbacks, `ZakatSetting` and `ZakatAccountChoice` `after_commit` |
| BR2 | Each member is assessed on their own. | One `ZakatSetting`, `ZakatEvaluation` and set of choices per user (`User::ZakatPayer`) |
| BR3 | A hawl starts when wealth reaches nisab on or after the first day being checked. | `Zakat::WealthSeries#first_date`, `Zakat::HawlTracker`, `Zakat::NisabSeries`, `ZakatSetting#nisab_grams` |
| BR4 | The hawl lasts a lunar or a solar year. | `Zakat.hawl_end` uses `Zakat::HijriCalendar.anniversary` for lunar years and one Gregorian year for solar years. |
| BR5 | With continuity, wealth must stay at or above nisab every day of the hawl. | `Zakat::HawlTracker` (`continuous`) |
| BR6 | With continuous checks, falling below nisab breaks the hawl, which starts again when wealth reaches nisab. | `Zakat::HawlTracker`, stop reason `below_nisab` |
| BR7 | Members can choose start and end checks. A positive dip below nisab during the year preserves the hawl. | `ZakatSetting#hawl_method` selects `start_end`. Wealth must stay positive between checks (`wealth_gone`) and reach nisab on the last day (`below_nisab_at_end`). BR22 applies to both methods. |
| BR8 | A change in nisab alone can start or break a hawl. | Nisab is worked out for every day from that day's metal price, so a price change is enough |
| BR9 | A hawl can complete on a day with no transaction. | Every calendar day is walked; the daily job recalculates |
| BR10 | When a hawl completes and wealth is still at or above nisab, the next starts that day. | `Zakat::HawlTracker` |
| BR11 | Existing records are used; nothing is entered twice. | Daily `Balance` rows, `Transfer`, `ExchangeRate`, `MetalPrice` from the provider |
| BR12 | Every result is traceable. | `ZakatHawl` keeps the start, end or break date, the reason, the wealth and nisab at the start and at the break, and the lowest wealth; `ZakatEvaluation` keeps the settings used, each account's part and the disclosures |
| BR13 | All of a member's eligible accounts count together. | `Zakat::AccountBoard` and `Zakat::WealthSeries` |
| BR14 | A shared account is split equally using the current sharing rule across the selected history. Sure has no dated ownership percentages. | `Zakat::AccountBoard::Entry#share` and the ownership setting |
| BR15 | Everything is converted into one calculation currency. | `ZakatSetting#calculation_currency` |
| BR16 | Each day uses the rate for that day: the latest positive rate on or before it, at most five calendar days old. | `Zakat::RateTable` |
| BR17 | Each account has a Zakat treatment. | `ZakatAccountChoice` (counted, percent); without one, cash, investments and crypto count in full, cards and other liabilities are deducted, and property, vehicles, other assets and loans are left out |
| BR18 | Non-zakatable assets are left out. | Accounts in the Not counted column, or counted at 0% |
| BR19 | Debts are deducted as the member chooses. | The Deducted and Not deducted columns |
| BR20 | Adjust for confirmed transfers until settlement. A [transfer alone](#when-a-transfer-spans-a-gap-in-account-history) cannot establish a day's total without a recorded balance on an active counted account. | `Zakat::WealthSeries#in_transit_adjustments` applies each day's rate to confirmed transfers between counted accounts until settlement |
| BR21 | When a hawl completes, Zakat is 2.5% of net zakatable wealth (2.577% for a solar year). | `Zakat::RATES`, `ZakatSetting#rate`, `ZakatSetting#zakat_base` |
| BR22 | Missing history is disclosed, never counted as zero. | Estimates use available balances and flag incomplete history. No recorded balance on any active counted account or a missing required conversion makes wealth unknown. Both methods interrupt tracking for unknown wealth. Missing nisab interrupts tracking only on days that require the threshold (see [continuity methods](#continuity-methods)). |

## Regression tests

Run the calculation, settings, job and page checks using Rails' test database.

```sh
bin/rails test test/models/zakat test/models/zakat_setting_test.rb test/models/family/zakat_evaluable_test.rb test/models/metal_price/importer_test.rb
bin/rails test test/controllers/zakat_controller_test.rb test/controllers/settings/zakat*_test.rb test/jobs/zakat*_test.rb
bin/rails test test/controllers/reports_controller_test.rb -i '/Zakat|failed_first_calculation/'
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
Sure can still apply new settings when stored quotes cover every day
within the carry window and include the previous weekday's close. The data gaps list shows the
quote date used. Otherwise the job keeps the last successful result and
reports a failed calculation. Technical details stay in the logs.
The provider supplies up to ten years of history. Earlier days without
prices appear as gaps in the calculation.

Exchange rates use Sure's five-day nearest-rate window. If an exchange
rate import fails, Sure logs the failure and evaluates the available
history using stored rates. A recorded zero contributes zero without a
rate. A nonzero foreign balance or a transfer in transit still needs its
own conversion. Converting the USD metal price can also require a rate.
Where a required conversion is unavailable, the affected value stays
unknown and the first gap is disclosed. This can produce an incomplete
estimate even when the refresh itself succeeds.

Each evaluation stores the source quote date (`metal_price_on`) alongside
the rate in its input snapshot. This date is independent of member
preferences. A later import cannot change the date shown for a saved
estimate. Older evaluations omit the date until recalculated.

## Demo data

`Demo::Generator#generate_default_data!` turns Zakat on for both members.
The partner co-owns the joint checking account and a card and uses the silver
nisab and a solar year. The demo fetches metal prices but never writes
exchange rates, since that table is shared by every family.
