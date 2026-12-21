# Zakat engineering decisions

The monthly chart and the hawl history could disagree about the same day.
That discrepancy led me to review how Sure calculates, saves and explains
Zakat. See the [calculation rules](RULES.md) for settings and assumptions.

## Why these changes belong together

Three questions guided the work: correctness (consistent chart and hawl),
safe saved results (refresh, freshness and access), and verification
(account totals, paired dates and warnings).

The optional start date limits reviewed history without deleting records.
Automatic tracking remains the default; a chosen date cannot override
eligibility or continuity. Payment tracking, dated ownership and new
policy choices require additional records or decisions.

## One calculation for the chart and the hawl

With wealth rising from $1,000 to $2,000 above nisab, the old chart showed
$50 at 2.5% while the selected minimum basis yielded $25.
[Calculation](../../app/models/zakat/calculation.rb) now asks
[HawlTracker](../../app/models/zakat/hawl_tracker.rb) for monthly estimates.
Both show $25; the anniversary uses the ending hawl's minimum before reset.
The [month-end regression](../../test/models/zakat/evaluator_test.rb#L182)
checks breaks; the [anniversary regression](../../test/models/zakat/hawl_tracker_test.rb#L103)
checks the boundary.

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

A member with $1,000 in the bank and $200 card debt has $800 net.
A $100 card credit before the bank debit temporarily makes it appear $900.
[WealthSeries](../../app/models/zakat/wealth_series.rb) offsets confirmed
transfers between counted accounts until settlement: negative for a card
credit first, positive for a bank debit first, using each day's exchange rate.
The [account breakdown](../../test/controllers/zakat_controller_test.rb#L148)
shows the adjustment; [card payment tests](../../test/models/zakat/wealth_series_test.rb#L109)
check its removal.

A $1,000 transfer from a bank disabled before the credit posts illustrates
the distinction between recorded zero and missing history.

| Day | Event | Receiver recorded $0 earlier | Receiver's first record is the credit |
| --- | --- | ---: | ---: |
| 1 | Sender holds the funds | $1,000 | $1,000 |
| 2 | Debit posts | $1,000 | $1,000 |
| 3 | Sender is disabled | $1,000 | Unknown |
| 4 | Credit posts | $1,000 | $1,000 |

Without a recorded balance on an active counted account, wealth is unknown.
[Paired tests](../../test/models/zakat/wealth_series_test.rb#L166) distinguish
recorded zero from missing history: automatic tracking has a gap on day
three, and a manual check starting then first establishes wealth on day four.

## Saving a result when jobs overlap

The daily calculation runs outside the atomic write transaction.
[ZakatEvaluation.replace_for!](../../app/models/zakat_evaluation.rb#L28)
locks the member row even before the first estimate, checking calculation
date and start time so an older job cannot overwrite a newer result.
A failed history write rolls back the estimate.
[Overlap and rollback tests](../../test/models/zakat/evaluator_test.rb#L190)
reproduce out-of-order completion in one process; parallel database
contention remains untested.

## Protecting totals after a share is revoked

Hiding an account name still exposes its balance through subtraction.
Both pages call [visible_zakat_evaluation](../../app/models/user/zakat_payer.rb#L18)
to check account rows, disclosures and historical IDs. Any inaccessible
account suppresses the entire estimate until a safe replacement exists.
The [revocation test](../../test/controllers/zakat_controller_test.rb#L16)
forces refresh failure on both pages. Ordinary provider outages can leave
an authorized previous result visible with a warning.

## Reusing a quote without hiding a gap

Friday's gold close can support Saturday, but Monday's price cannot change
Saturday's eligibility. Lookback is limited to five calendar days for
exchange rates and seven for metals.
On a failed metal request, [MarketData](../../app/models/zakat/market_data.rb)
checks the opening quote, internal gaps and previous weekday's close.
If coverage fails, Sure retains the previous calculation and warns.
[Price tests](../../test/models/zakat/evaluator_test.rb#L252)
cover expired rates, internal gaps and weekends.

## Which missing inputs can change the result?

A member has $20,000 in savings and a recorded balance of €0. Losing the
EUR exchange rate used to turn the entire total into an unknown amount.
[The new balance tests](../../test/models/zakat/wealth_series_test.rb#L209)
show that zero still counts as a record. A nonzero balance or a separate
transfer in transit can change the total and still needs its own rate.

Start and end checks need the threshold (nisab) at both endpoints. Between
them, a known positive balance keeps the hawl running even if the day's
threshold is unavailable. That balance still matters for the minimum.
The estimate for that day stays unknown. [The tracker tests](../../test/models/zakat/hawl_tracker_test.rb#L149)
cover both boundaries, missing wealth and a drop to zero. Continuous
checks still need the daily threshold.

A later quote can restore today's estimate while leaving an earlier hawl
unverified. [Reports](../../test/controllers/reports_controller_test.rb#L2552)
flags the period containing the interruption and the one containing its
scheduled completion. This keeps an empty table from implying that the
member definitely completed no hawls.

## Choosing where to start and when a year ends

A balance carried from before the chosen date still counts,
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

A hypothetical $250 at a $10,000 nisab confused today's actual $0 estimate,
so I removed that preview. The account table groups currencies and shows
the counted share; the [chart distinguishes unknown from zero](../../test/controllers/zakat_controller_test.rb#L135).
Both pages label previous results and delayed or failed refreshes.
[Successful syncs](../../test/models/family/zakat_evaluable_test.rb#L51)
request recalculation; failed syncs leave the estimate alone.
A [failed calculation](../../test/controllers/zakat_controller_test.rb#L217)
stops polling and allows retry.

## What the records cannot tell us

Members choose which shares to include; different divisors can overcount
or undercount a shared balance ([ownership example](RULES.md#shared-account-limits)).
The [percentage test](../../test/models/zakat/evaluator_test.rb#L226)
checks that an asset percentage applies only to the member's share.
The minimum basis combines wealth without tracking asset acquisition dates.
Sure does not track payments, so completed estimates may include amounts
already paid. See [rules and assumptions](RULES.md#calendar-and-calculation-basis).

## Future improvements for Sure

These suggestions for Sure's shared models also affect household reports.
The current changes retain existing account and transfer rules.

- **Who owns the money?** Giving a family member [access to an account](../../app/models/account_share.rb)
  in June can change the [equal split](../../app/models/zakat/account_board.rb#L90)
  applied to January. Recording ownership percentages and effective dates
  separately from access would let someone help manage an account without
  changing past estimates.
- **How far back do the records go?** Sure can [infer an opening date](../../app/models/account/opening_balance_manager.rb#L13)
  from the earliest entry. If an import starts in March, the account may
  have existed in February. A “History available from” label would help
  members spot gaps before relying on a yearly total.
- **When did the money move?** [Transfer#date](../../app/models/transfer.rb#L260)
  returns the credit date. A card payment can appear on Monday and leave
  the bank on Tuesday. Exposing both posting dates on the transfer would
  let other reports reuse the [same dates Zakat checks](../../app/models/zakat/wealth_series.rb#L204)
  and explain a temporary difference in balances.
