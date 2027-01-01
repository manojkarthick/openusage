# Antigravity

Tracks pool quotas for Antigravity using the official `agy` CLI (`agy usage --json`) and your existing `agy` login.

## What it tracks

Antigravity reports two shared quota pools, each with a rolling 5-hour and a weekly window:

| Metric | Meaning |
|---|---|
| Session | The shared Gemini pool, rolling 5-hour window |
| Weekly | The same Gemini pool's weekly window |
| Claude | The shared non-Gemini pool (Claude, GPT models), rolling 5-hour window |
| Claude Weekly | The same non-Gemini pool's weekly window |
| Usage Trend | Daily token usage from local Antigravity conversations |
| Today / Yesterday / Last 30 Days | Local token usage and estimated API-equivalent spend |

The shared Gemini pool is named Session and Weekly to match the other providers' rows. Gemini 4 Argon uses this shared Gemini pool on every plan; paid Pro plans no longer have a separate Argon quota. The shared non-Gemini pool (Claude and GPT models) is shown under the Claude name, like Codex's Spark pair. The CLI reports quota fractions, while token usage and estimated spend come separately from local conversation databases.

While a pool's rolling 5-hour window has no usage yet, that meter reads **Not started** on the trailing label instead of a reset countdown; hover explains that the session begins after your first message. The weekly meters always show a normal reset countdown.

## Where credentials come from

OpenUsage never asks for a token or reads Antigravity's Keychain items directly — it runs `agy usage --json` using whichever account is currently signed in to the `agy` CLI.

If `agy` is missing or older than `1.5.22`, you'll see *Install Antigravity CLI (agy) 1.5.22 or later, then try again.* If you aren't signed in to `agy`, you'll see *Run `agy` to sign in and try again.*

## Spend and usage history

OpenUsage reads generation token counts, including the fixed system prompt, from every `~/.gemini/antigravity*/conversations` store (the `agy` CLI, the Antigravity IDE, the Antigravity 2.0 app, and ACP sessions) and estimates their API-equivalent cost using the shared [model pricing](../pricing.md). Today, Yesterday, and Last 30 Days contribute to the Total Spend card alongside the other providers. These are estimates, not charges from your Antigravity subscription, and conversation data never leaves your Mac. Previously scanned conversations are reused on refresh, so only new generation records need to be read.

When the model picker is on its default, Antigravity logs a placeholder ID (`gemini-default`, `gemini-pro-default`) and records the model that actually served the turn as a display label such as "Gemini 3.1 Pro (High)". OpenUsage prices those turns by that label, falling back to the placeholder ID when the label has no known rate (`gemini-pro-default` prices as Gemini 3.1 Pro). Anything that still cannot be priced remains visible in the unknown-models warning.

The model breakdown groups by model family: effort variants such as `gemini-3.1-pro-low`, display labels, and placeholder IDs all count under one `gemini-3.1-pro` row, since they bill at the same rate. Names OpenUsage cannot map keep their raw text. Prompt-context records that carry no model and no generated tokens are not generations and are ignored.

Subagents that Antigravity launches with a model tier (`flash_lite`, `flash`, `pro`) are logged with a `-tiered` model ID, such as `gemini-3.7-flash-tiered`. That is the same model at the same rate, so it counts under the base model's row.

Gemini 4 Argon, Carbon, Hydrogen, and Neon trial, preview, and effort variants use the bundled [API rates](../pricing.md) and share one breakdown row per model, such as `gemini-4-argon`. Hydrogen subagents are logged as `gemini-4-hydrogen-tiered-high` or `-tiered-xhigh`, which also count under `gemini-4-hydrogen`. Pricing updates also restore token counts and estimated spend for previously scanned local conversations on refresh.

The transcript logs don't include token accounting, so they aren't used. Missing or unpriced models aren't assigned an invented price, and unusually large generation records are skipped with a warning to keep memory usage bounded.

## Troubleshooting

- **"Install Antigravity CLI (agy) 1.5.22 or later…"** — install or update `agy` so `agy usage --json` is available in `~/.local/bin/agy`, `/opt/homebrew/bin/agy`, `/usr/local/bin/agy`, or mise's `antigravity-cli` install directory, then refresh.
- **"Run `agy` to sign in and try again."** — run `agy` in a terminal to complete sign-in, then refresh.
- **Where did Argon Weekly go?** — Google retired Pro's separate Argon quota. Argon now draws from the shared Gemini pool, shown by Session and Weekly.
- **A meter shows "No data"** — that pool/window wasn't in the latest response (some tiers only report certain windows). The other meters still update.
- **Spend or usage history shows "No data"** — Antigravity hasn't written usable conversation databases yet. Run an Antigravity or `agy` session, then refresh.
- **Where did the Gemini Pro and Flash meters go?** — merged: both models draw from the one shared Gemini pool, which is now the single Session meter.
- **Quotas look full after heavy use** — the 5-hour windows reset on a rolling basis and the weekly windows once a week; the reset time is shown on each meter.

## Under the hood

OpenUsage locates `agy` in standard install paths (`~/.local/bin/agy`, `/opt/homebrew/bin/agy`, `/usr/local/bin/agy`, and mise's `antigravity-cli` global/latest paths) and runs `agy usage --json` with `AGY_CLI_DISABLE_AUTO_UPDATE=true`. The four shared-pool windows are mapped by their bucket IDs (`gemini-5h`, `gemini-weekly`, `3p-5h`, `3p-weekly`); unknown or disabled buckets are ignored. Spend history comes from the generation-accounting protobuf records in each local conversation database.

Thanks to [FelixIsaac](https://github.com/FelixIsaac) for identifying the conversation-database source and contributing the original SQLite/protobuf implementation in [issue #1120](https://github.com/robinebers/openusage/issues/1120) and [pull request #1058](https://github.com/robinebers/openusage/pull/1058).
