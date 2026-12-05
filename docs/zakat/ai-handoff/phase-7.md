# Phase 7 handoff: Claude Code skills

Read [phase-6.md](phase-6.md) first. Phase 7 changes no app code. It sets up the skills the next
Zakat phases are built with.

## What Phase 7 added

| Piece | Where | Notes |
| --- | --- | --- |
| Plugins offered to the project | `.claude/settings.json` | superpowers, rubypowers and jr-rails-classic, from their GitHub marketplaces. Claude Code asks each person to trust them on first open. |
| Copied skills | `.claude/skills/` | The 15 skills of rails_ai_agents' 37signals pack (Minitest and fixtures), unchanged, with the MIT notice in `THIRD_PARTY_NOTICES.md`. |
| Guide | [`docs/llm-guides/claude-skills.md`](../../llm-guides/claude-skills.md) | What each source adds, what runs on its own, and a table of where the skills disagree with Sure. Sure's rules win. |
| Ignore rule | `.gitignore` | `docs/handoffs/`, where rubypowers saves its compaction notes. |

## Gotchas

- The copied skills were written for other apps. Five disagree with Sure (jobs, caching,
  migrations, tenancy, sign-in), and a few more in smaller ways; the guide lists them all. Check
  the table before following a skill on any of those topics.
- superpowers and rubypowers both load an introductory skill at session start. Their working
  methods overlap. Use rubypowers' Ruby and Rails skills where both have one.
- Commit and push only when the person asks, whatever a skill's workflow says. Phases still land
  as one commit and one pull request into `feature/zakat`.

## Next phases

The business rules the person set on 2026-12-05 (22 rules) are planned as Phases 8–10:

- **8, per-person wealth:** each person's own share of every account (owner plus members it is
  shared with who count it in their finances, in equal parts), with their own currency, debt and
  jewellery choices, and payments recorded per person.
- **9, hawl from full history:** no typed anniversary. A hawl starts the first day wealth
  reaches nisab, and every hawl is listed with its start, breaks and completion. Missing data is
  disclosed, never counted as zero.
- **10, prices and checks:** gold and silver prices only from the API (no manual entry; gold is
  the default nisab, silver can be chosen), a daily check and one after each sync, and a test that
  transfers between a person's own accounts leave their wealth unchanged.

The rate stays at 2.5% for a lunar year and 2.577% for a solar year.
