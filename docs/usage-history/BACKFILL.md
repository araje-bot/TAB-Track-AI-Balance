# Past activity (history backfill, v5.1)

TAB fills in days from before it was installed, using logs that Claude Code and Codex already keep on this Mac.

## Sources
- **Claude Code**: `$CLAUDE_CONFIG_DIR/projects/**/*.jsonl`, else `~/.claude/projects/**/*.jsonl`. Reads `assistant` lines: `timestamp`, `sessionId`, `message.id`, `requestId`, `message.model`, `message.usage` (input, output, cache write, cache read).
- **Codex**: `$CODEX_HOME/sessions/**/rollout-*.jsonl` and `$CODEX_HOME/archived_sessions/`, else `~/.codex/...`. Reads `session_meta` (session id), `turn_context` (model) and `token_count` events (`info.total_token_usage`, `info.last_token_usage`, `rate_limits`).

## Rules
- Read only and local only: files are opened for reading, never written, moved or deleted, and nothing is sent over the network. Links and non-regular files are skipped. Only files changed within the kept 6 months are read.
- Files are streamed in 1 MB chunks; a byte prefilter skips lines without usage before any JSON parsing. On the author's Mac, 24 files (largest 517 MB) take about 8 s and peak at ~130 MB.
- Kept per day: token counts, top model, number of sessions, and for Codex the share of the limit. No message text.
- Days are local days (this Mac's time zone).
- Deduplication: Claude Code writes one reply as several lines with the same usage, and resumed sessions copy earlier lines; a reply counts once per (`message.id`, `requestId`), taking the larger if they differ. Codex: per session (by `session_meta` id), events with the same time and totals count once; tokens come from rises in the running total, so per-turn and cumulative numbers are never added together. `last_token_usage` is used only when a file has no running total.
- Merging (`UsageHistory.mergeEstimated`): only days before the first live day and before today; never a day TAB tracked live; every day is marked `estimated`. Running it again changes nothing.
- A day TAB later tracks live replaces an estimated one.

## Levels
- Claude Code logs have no share of the limit. Those days are Light / Moderate / Heavy against the person's median active day of weighted tokens (input + cache write + output + 0.1 × cache read): under 0.75× Light, under 1.5× Moderate, else Heavy.
- Codex `rate_limits` are replayed through the live diary rules, so those days get an estimated share (shown with "≈").

## Screens
- Tooltip and selected day say "Estimated from local logs"; token-only days show "—" for the limit.
- This month counts estimated days as active; the average day uses only days with a known share.
- Plan check counts estimated days toward its 14 days, but compares weeks only from live days or Codex days with a share. With only token days it shows "Ready after a week of TAB's own readings".

## When it runs
- Once per app: on the first launch with this version, and when Claude or ChatGPT is connected. Removing an app removes its history and lets a later connect import again.
- Settings → Past activity → "Import past activity", any time.
- Never in previews, sample stores or the self-test (it only reads fixture files it writes to a temporary folder).

## Not verified
- Codex's log format was checked against TAB's own reader, not real files: this Mac has no Codex sessions.
- Compressed Codex files (`.jsonl.gz`, `.jsonl.zst`) are counted and skipped until a real one shows the format.
