# Claude Code skills

The project offers Claude Code four outside skill sets. Two kinds are set up differently:

| Source | What it adds | How it is set up |
| --- | --- | --- |
| [obra/superpowers](https://github.com/obra/superpowers) | Working methods: brainstorming, plans, test-driven development, systematic debugging, code review, verification before completion | Plugin `superpowers@superpowers-marketplace`, offered by [`.claude/settings.json`](../../.claude/settings.json) |
| [lucianghinda/rubypowers](https://github.com/lucianghinda/rubypowers) | The same methods tuned for Ruby and Rails, plus Ruby, Rails guides, Brakeman, Sandi Metz rules, Hotwire and commit-message skills | Plugin `rubypowers@rubypowers`, offered by `.claude/settings.json` |
| [julianrubisch/skills](https://github.com/julianrubisch/skills) | `jr-rails-classic`: classic Rails conventions, Minitest with fixtures | Plugin `jr-rails-classic@jr-rails-skills`, offered by `.claude/settings.json` |
| [ThibautBaissac/rails_ai_agents](https://github.com/ThibautBaissac/rails_ai_agents) | The 15 skills of its 37signals pack (Minitest and fixtures) | Copied unchanged into [`.claude/skills/`](../../.claude/skills); licence in [`THIRD_PARTY_NOTICES.md`](../../.claude/skills/THIRD_PARTY_NOTICES.md) |

Claude Code asks each person to trust the three plugin marketplaces the first time it opens the
project. Nothing is installed until they agree. The copied skills load with the project.

Not taken from rails_ai_agents: its main `.claude/` pack (RSpec agents and rules), its hooks, its
statusline, its Sentry MCP server and its spec-driven workflow. The other three jr-rails plugins
(`new`, `bootstrap`, `phlex`) set up new apps or a view library Sure does not use; `pr-tour` and
`second-opinion` run other tools. Turn them on in your own settings if you want them.

## What runs on its own

- superpowers and rubypowers each add a session-start hook that loads their introductory skill
  into the session. The two overlap; both stay on because their Rails-specific and general skills
  differ.
- rubypowers also saves a handoff note to `docs/handoffs/` before a session is compacted, and reads
  it back after. That folder is in `.gitignore`.
- Nothing else runs: no permission changes, no formatter hooks, no MCP servers.

## Sure's rules win

These skills were written for other apps. When one disagrees with [`AGENTS.md`](../../AGENTS.md) or
a guide in this folder, follow Sure. The known differences:

| Skill says | Sure does |
| --- | --- |
| `job-patterns`: Solid Queue, never Sidekiq | Sidekiq with sidekiq-cron. Keep jobs thin and call model methods, as the skill says. |
| `caching-patterns`: Solid Cache | Redis cache store. `Family#build_cache_key` with `invalidate_on_data_updates` for family data. |
| `migration-patterns`: `account_id` on every table, no foreign keys | Tenancy is the family: `family_id`, or reached through the account. Foreign keys are used. Use the current Rails migration version, and never run migrations yourself. |
| `multi-tenant-setup`: URL-based accounts, `Current.account` | `Current.family` and `Current.user`. Never `current_user`. |
| `auth-setup`: passkeys and magic links, no passwords | Sure's own sessions, passwords, MFA and OIDC. Don't change sign-in from a skill's advice. |
| `crud-patterns`: no member or collection routes | Prefer new resources for new state, but leave existing member routes alone. |
| `state-records`: no booleans for business state | Booleans and AASM are used. Follow the nearby model. |
| `testing-patterns`: avoid mocks and stubs | Mocha stubs for providers and outside services, VCR for recorded HTTP. See [testing](testing.md). |
| `api-patterns`: same controllers, different formats | API v1 lives in `app/controllers/api/v1/`, with rswag documentation specs. See [API endpoint consistency](api-endpoint-consistency.md). |
| `event-tracking`: a generic `Event` model | Sure has none. Use `DebugLogEntry.capture` for support diagnostics. |
| `jr-rails-classic`: Pundit-free, no Redis, Phlex optional | Sure has Pundit, Redis and ViewComponent (`DS::*`). Use the [design system](design-system.md). |
| superpowers / rubypowers: commit and push as you go, use worktrees | Commit and push only when the person asks. The [development guide](development.md) lists the checks before a pull request. |

## Updating

The plugins update through Claude Code's plugin manager. To refresh the copied skills, copy
`.claude_37signals/skills/` from rails_ai_agents again, update the commit in
`THIRD_PARTY_NOTICES.md`, and check the table above still holds.
