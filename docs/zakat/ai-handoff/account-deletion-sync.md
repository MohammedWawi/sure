# Recalculating after an account is deleted

Zakat recalculates from Sure's own sync: every transaction add, edit,
delete and import already queues an account or family sync, and the sync's
post-sync step (`Account::Syncer` and `Family::Syncer#perform_post_sync`)
calls `Family#evaluate_zakat_later`. Deleting a whole account queued no
sync, so the stored result kept the deleted account until the daily job.

## What changed

- `Account` has `after_destroy_commit -> { family.sync_later }`, the pattern
  `MonarchImport` already uses. The family sync's post-sync step then
  recalculates Zakat, along with transfer matching, rules and Reports.
- It is skipped when the whole family is deleted (`destroyed_by_association`)
  and for the accounts `Family::FinancialDataReset` removes: they are flagged
  with `skip_family_sync_on_destroy`, since the reset must leave no syncs
  behind and `FamilyResetJob` syncs the family once afterwards.
- `docs/zakat/RULES.md` lists account deletion among the triggers (BR1).

## How to test

- `bin/rails test test/models/account_test.rb test/models/family/financial_data_reset_test.rb`
- By hand: delete an account that counts for Zakat; once the family sync
  finishes, `/zakat` no longer lists it.

## Gotchas

- `Account#zakat_account_choices` uses `dependent: :delete_all`, so removing
  the choices fires no callback; the family sync is what triggers the
  recalculation.
- Another bulk path that deletes many accounts should set
  `skip_family_sync_on_destroy` and sync the family once itself.
