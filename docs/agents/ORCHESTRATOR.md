# Orchestrator (`orchestrator/`)

A deterministic state-graph runner that drives headless Claude Code through the delivery graph. Each
side effect goes through an injected port, so the same graph runs live, in `--dry-run` and in tests.

```mermaid
flowchart LR
    Intake["1. intake<br/>necessity validator (read-only agent)"] -->|reject / clarify| Reply["reply → requester"]
    Intake -->|approve| PM["2. pm<br/>labeled GitHub issue + spec in worktree"]
    PM --> Eng["3. eng_review<br/>read-only agent, notes on the issue"]
    Eng --> Dev["4. dev<br/>Claude Code in an isolated git worktree"]
    Dev --> QA["5. qa<br/>lint · typecheck · unit · int · contract · drift · E2E<br/>+ red-team agent (IDOR, SQLi/XSS, races, invariants)"]
    QA -->|fail & loops left| Dev
    QA -->|3 loops or token/$ budget hit| Esc["escalate → human<br/>(issue comment + phone)"]
    QA -->|pass| DeployDev["6. deploy_dev<br/>push branch, evidence PR, dispatch deploy-dev.yml,<br/>reply preview URL + tokens + $"]
    DeployDev --> Wait{{"await_approval<br/>(human)"}}
    Wait -->|"orch approve / Telegram /approve, PR merged"| Prod["7. deploy_prod<br/>dispatch deploy-prod.yml on main"]
```

## Guarantees and where they live
| Guarantee | Implementation | Test |
| --- | --- | --- |
| Durable state and trace per run | `store.ts`: `state.json` is replaced atomically (tmp + rename), `events.jsonl` is append-only with enter/exit/ms, usage (tokens, $) per agent call, notes and errors | `FileStore persists state…` |
| Resume after a crash | `advance()` restarts at the persisted node. Side effects (issue, branch, PR) are recorded on state the moment they happen, so a retry never duplicates them | `a crash mid-run is resumable…` |
| Hard budgets | `engine.ts` checks tokens and $ before **and** after every agent call. Dev↔QA loops are capped at 3 (`ORCH_MAX_LOOPS`, `ORCH_MAX_TOKENS`, `ORCH_MAX_USD`). Hitting any limit → `escalate` | `hard cost/token budget…`, `escalates … after 3 loops` |
| Isolation | One `git worktree` per run, cut from `origin/<base>`. Pushing or working on `main`/`master`/`prod` throws. The commit guard refuses `.env`/`*.pem`/keys | adapters + `FakeGit` push guard |
| Issue traceability | `pm` opens a labeled issue (`ai-agent`, `feature`/`bug`, `phone-triggered` for Telegram). Every commit says `Refs #N`. The PR says `Closes #N` | `happy path`, `labels phone requests…` |
| Evidence-rich PR | `prBody()`: request, spec summary, eng notes, QA table, red-team counts, tokens/$/loops | `happy path` |
| TDD for bugs | `kind=fix` → the dev prompt requires a failing regression test before the fix | `bug fixes tell the dev agent…` |
| Least privilege | Only `pm` and `dev` can edit, with a tool allow-list. intake, eng_review and red-team run in plan mode (read-only). Prompts go over stdin with no shell, so they cannot inject commands | `…every other agent is read-only` |
| Human gate for prod | `await_approval` stops the run. `approve` deploys **only after a human merged the PR**, and only `main` | `prod promotion needs the PR merged…` |

## Usage
```bash
pnpm --filter @silteme/orchestrator orch run "Let sellers add a private note to an order"
pnpm --filter @silteme/orchestrator orch status [<run-id>]
pnpm --filter @silteme/orchestrator orch approve <run-id>
pnpm --filter @silteme/orchestrator orch resume <run-id>
pnpm --filter @silteme/orchestrator orch report --out docs/agents/finops.md
# Same graph with scripted agents and fake GitHub: no tokens, no side effects
pnpm --filter @silteme/orchestrator orch run "…" --dry-run
```
Runtime: Linux, macOS or WSL with `git`, `gh` (authenticated), `pnpm` and Claude Code (`claude`, logged in).
Commands run without a shell, so Windows `.cmd` shims are not supported.

## Status (honest)
- Graph, budgets, persistence, adapters and the FinOps report are implemented, with 15 tests.
- **No live run has been recorded yet.** It needs Claude Code + `gh` on a Linux/WSL box, plus the deploy
  workflows from #29 and a `dev.` domain. The first live runs will export their `events.jsonl` to
  `docs/agents/runs/`, and `orch report` regenerates `docs/agents/finops.md`.
- The `--dry-run` scripted agent approves every request; it only proves the plumbing, not the judgement.

Design review: [reviews/orchestrator-eng-review.md](reviews/orchestrator-eng-review.md) (gstack `plan-eng-review`, runner profile).

## Phone → dev (Telegram text or voice) — #25

```mermaid
sequenceDiagram
  participant P as Phone (Telegram)
  participant B as phone bot (long polling)
  participant G as Gemini STT
  participant O as Orchestrator graph
  participant GH as GitHub
  P->>B: text or 🎙 voice note
  B->>B: chat id allow-listed? (else ⛔ + id)
  opt voice
    B->>G: audio (ogg, ≤180 s)
    G-->>B: transcript (kk / ru / en)
    B-->>P: 🎙 Heard: “…”
  end
  B->>O: startRun({source: telegram, voice})  — one at a time, others queued
  O->>GH: intake → issue labeled phone-triggered → PR (Closes #N) → deploy-dev.yml
  O-->>P: ✅ Ready on dev: https://dev.silteme.kz, PR link, tests, tokens/$ · /approve <id>
  P->>B: /approve <run-id> (after a human merges the PR)
  B->>O: approve → deploy-prod.yml (prod environment approval)
```

Run it on the machine that has `claude` and `gh` logged in:

```bash
TELEGRAM_DEV_BOT_TOKEN=... ORCH_ALLOWED_CHAT_IDS=<team chat id> GEMINI_API_KEY=... \
  pnpm --filter @silteme/orchestrator bot            # add --dry-run to rehearse with scripted agents
```

Commands: `/status [run-id]`, `/approve <run-id>`, `/help`. Tests: `orchestrator/test/phone.test.ts`. They cover the allow-list, the single-flight queue, voice transcription and its failure paths, the commands, and one end-to-end pass through the real graph with scripted agents.

For grading, put the run log (`orchestrator/.runs/<id>/events.jsonl`, exported to `docs/agents/runs/`), the `phone-triggered` issue, the PR and chat screenshots in `presentation/dev-info.md`.
