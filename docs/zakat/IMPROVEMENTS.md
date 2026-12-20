# Zakat engineering decisions

A member who sees two different estimates for the same day needs to know
which one to trust. I started with that discrepancy and traced the numbers
from Sure's account history to the Zakat page and Reports. The
[calculation rules](RULES.md) cover settings, assumptions and data requirements.

## One calculation for the chart and the hawl

Suppose a member chooses the lowest wealth held during a hawl. Their wealth
starts at $1,000 and reaches $2,000 by month end, staying above nisab
throughout. At the lunar rate of 2.5%, the old chart showed $50 because
it always used the closing balance. The hawl estimate used the selected
minimum and showed $25.

[Calculation](../../app/models/zakat/calculation.rb) now asks
[HawlTracker](../../app/models/zakat/hawl_tracker.rb) for monthly estimates
as it checks each day for eligibility. On the anniversary the tracker uses
the ending hawl's minimum before starting the next period. Both figures
in the example now show $25. The [month-end regression](../../test/models/zakat/evaluator_test.rb#L182)
checks that a break resets the minimum. The [anniversary regression](../../test/models/zakat/hawl_tracker_test.rb#L103)
checks the value on the boundary itself.

```mermaid
flowchart TD
    Sync[Successful account or family sync] --> Job[ZakatEvaluationJob]
    Change[Settings, sharing or transfer changes] --> Job
    Daily[Daily evaluation] --> Job
    Job --> Eval[Evaluator]
    Eval --> Board[AccountBoard selects accounts and shares]
    Board --> Market[MarketData imports required quotes]
    Market --> Wealth[WealthSeries]
    Market --> Nisab[NisabSeries]
    Wealth --> Calc[Calculation and HawlTracker]
    Nisab --> Calc
    Calc --> Save[Check freshness and save estimate with history]
    Save --> Access[Check account access on each read]
    Access --> Zakat[Zakat]
    Access --> Reports[Reports]
```

## Reconciling balances while money moves

A member has $1,000 in the bank and owes $200 on a card. A $100 card
payment reduces the debt a day before the bank records the debit. Subtracting
the reported debt of $100 from the bank balance that evening gives $900.
The member still has $800 net.
That temporary $100 difference could start a hawl or change an estimate
on its final day.

[WealthSeries](../../app/models/zakat/wealth_series.rb) offsets the first
posting of a confirmed transfer between counted accounts until the second
posts. A card credit requires a negative adjustment. A bank debit that
posts first requires a positive one. Each intervening day uses its own
exchange rate. The [account breakdown](../../test/controllers/zakat_controller_test.rb#L148)
shows the adjustment separately so members can reconcile the total.
[Card payment tests](../../test/models/zakat/wealth_series_test.rb#L109)
check both the temporary offset and its removal at settlement.

The more difficult case is a transfer from a bank that becomes disabled
before the receiving bank records the credit. Sure keeps the sender's
history up to its cutoff. Consider a $1,000 transfer with no other counted
accounts.

| Day | Event | Receiver recorded $0 earlier | Receiver's first record is the credit |
| --- | --- | ---: | ---: |
| 1 | Sender holds the funds | $1,000 | $1,000 |
| 2 | Debit posts | $1,000 | $1,000 |
| 3 | Sender is disabled | $1,000 | Unknown |
| 4 | Credit posts | $1,000 | $1,000 |

The transfer tells us how much moved. Without a recorded balance on any
active counted account, the rest of the member's position is unknown.
[Paired tests](../../test/models/zakat/wealth_series_test.rb#L166) distinguish
a recorded zero from missing history. In the second case an automatic
calculation has a gap on day three. A manual check starting that day
can first establish wealth on day four.

## Saving a result when jobs overlap

The original evaluator calculated and saved the estimate and its hawls
inside one transaction. I kept the atomic write and moved the daily
calculation outside it. The job now holds the member lock only while
checking and saving the result.

Two jobs can still finish out of order. A slow price request could let an
older calculation finish after the member switches from a lunar to a solar
year. [ZakatEvaluation.replace_for!](../../app/models/zakat_evaluation.rb#L28)
locks the member row, which exists even before the first estimate. It
checks the calculation date and start time against the saved result before
replacing anything. A failed history write rolls back the estimate too.

The [tests for overlapping jobs and rollback](../../test/models/zakat/evaluator_test.rb#L190)
cover rollback and deliberately finish a second calculation during the
first one's import. This reproduces the ordering problem in one process.
It leaves database contention between parallel workers untested.

## Protecting totals after a share is revoked

Hiding a bank's name still leaves its balance in the total. Someone who
knows their own balance could infer the other account's value by subtraction.
Historical periods and warnings can reveal information too.

Both pages call [visible_zakat_evaluation](../../app/models/user/zakat_payer.rb#L18)
before displaying a saved result. The check covers account rows, disclosures
and stored historical account IDs. If any referenced account is inaccessible,
Sure withholds the entire estimate until it can show a safe replacement.
The [revocation test](../../test/controllers/zakat_controller_test.rb#L16)
forces a refresh failure and checks both pages. An ordinary provider outage
can leave an authorized previous result visible with a warning.

## Reusing a quote without hiding a gap

Friday's gold close can support a Saturday start. Carrying the same price
through a prolonged outage could make a member appear continuously eligible
without evidence. The original calculation could flag an old final quote
while still applying it. Sure now looks back at most five calendar days
for exchange rates and seven for metal prices. Monday's price cannot
change Saturday's eligibility.

When a metal request fails, [MarketData](../../app/models/zakat/market_data.rb)
checks the opening quote, each gap and the previous weekday's close before
reusing stored prices. A fresh final quote alone says nothing about the
weeks in between. If coverage fails, Sure keeps the previous calculation
and reports the failed refresh. The [price tests](../../test/models/zakat/evaluator_test.rb#L252)
exercise expired rates, an internal gap and weekend coverage.

## Choosing where to start and when a year ends

Automatic tracking still uses account history. A member who already
reviewed earlier years can choose a date to begin checking. The date
sets a lower bound. A balance carried from the previous day still counts,
and a member below nisab must wait for a qualifying day. Clearing the
choice [restores the earlier periods](../../test/models/zakat/evaluator_test.rb#L385).

Adding 354 days could complete a lunar hawl a day early. For instance,
1 Muharram 1447 falls on 27 June 2025 in the civil tabular calendar and
its anniversary falls on 17 June 2026. A dip on that last day matters
under both continuity methods.

[HijriCalendar](../../app/models/zakat/hijri_calendar.rb) computes anniversaries
locally. Its [calendar tests](../../test/models/zakat/hijri_calendar_test.rb#L16)
cover the extra day of Dhu al-Hijjah and a full 30-year cycle. The
[tracker tests](../../test/models/zakat/hawl_tracker_test.rb#L115) exercise
both methods and preserve Gregorian solar anniversaries. Local observations
can differ from tabular dates. Saved settings identify the calendar, so
[older estimates keep their fixed-day label](../../test/controllers/zakat_controller_test.rb#L74)
until recalculation.

## Giving members one answer they can verify

I removed a preview that estimated a payment at exactly nisab. With a
$10,000 threshold, a member below it could see $0 for today alongside a
hypothetical $250. Both numbers answered reasonable questions, but only
one described today's position.

The account table groups balances by currency and shows how much of the
member's share counts toward Zakat. The [chart distinguishes an unknown month from a known zero](../../test/controllers/zakat_controller_test.rb#L135).
Zakat and Reports label previous results and show when a refresh is delayed
or has failed. [Successful account and family syncs](../../test/models/family/zakat_evaluable_test.rb#L51)
request a recalculation. Failed syncs leave the saved estimate alone.
A [failed calculation](../../test/controllers/zakat_controller_test.rb#L217)
ends automatic polling and lets the member retry.

## What the records cannot tell us

Sure applies today's equal split to earlier balances. With two members
sharing $20,000, counting 12.55% of one member's half gives
[$1,255](../../test/models/zakat/evaluator_test.rb#L226). Account access
alone cannot prove that each person owned half throughout the year.
Accurate historical shares would require dated ownership records separate
from permissions in Sure's account model.

The minimum basis also treats combined wealth as one amount, without
tracking when each asset was acquired. Sure does not track Zakat payments.
A completed estimate may therefore include money the member has already
paid. See [rules and assumptions](RULES.md#calendar-and-calculation-basis)
for the choices that affect an estimate.
