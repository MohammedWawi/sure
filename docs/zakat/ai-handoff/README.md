# Zakat feature: handoff notes for AI agents

Short notes for an AI picking up the Zakat work, one per pull request. Read them in order, then
[`../RULES.md`](../RULES.md) for the rules the code applies.

| Phase | Note | What it covers |
| --- | --- | --- |
| 2 | [phase-2.md](phase-2.md) | Storage: profile, account treatments, metal prices, payments. Also sums up Phases 0 and 1. |
| 3 | [phase-3.md](phase-3.md) | Reading records: the daily wealth series built from Sure's balances. |
| 4 | [phase-4.md](phase-4.md) | Assessment: `Family#zakat_assessment`, monthly breakdown, live-data tests. |
| 5 | [phase-5.md](phase-5.md) | UI: the preview-gated Zakat page, how-we-calculated panel, settings forms, monthly chart. |
| 6 | [phase-6.md](phase-6.md) | Integration: end-to-end browser test, `zakat:demo` family, in-app rules page, submission notes. |
| 7 | [phase-7.md](phase-7.md) | Tooling: Claude Code skills and plugins for the next phases; no app code. |

## Working rules for this feature

- Work on a branch `zakat/phase-N` cut from `feature/zakat`. One commit per phase. Deliver each
  phase as a pull request into `feature/zakat` on the fork `MohammedWawi/sure`. Never push straight
  to `feature/zakat`, and never open anything against upstream `we-promise/sure`.
- Add a note here with every pull request.
- Follow the repository's `AGENTS.md`. For this feature that means: do not run migrations or start
  the server yourself, use `t()` for every string, use `DS::*` components, and run the full suite
  before pushing.
