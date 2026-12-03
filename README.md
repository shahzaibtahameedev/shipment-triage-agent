<div align="center">

# Shipment Triage Agent

**An AI agent that looks at a shipment problem, like a customs hold or a late truck, and tells logistics staff whether it matters and what to do next.**

![Node.js](https://img.shields.io/badge/Node.js-22-339933?logo=nodedotjs&logoColor=white)
![TypeScript](https://img.shields.io/badge/TypeScript-3178C6?logo=typescript&logoColor=white)
![LangGraph.js](https://img.shields.io/badge/LangGraph.js-1.x-1C3C3C?logo=langchain&logoColor=white)
![Angular](https://img.shields.io/badge/Angular-21-DD0031?logo=angular&logoColor=white)
![MCP](https://img.shields.io/badge/MCP-tool%20server-6E56CF)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-4169E1?logo=postgresql&logoColor=white)
[![agent-ci](https://github.com/shahzaibtahameedev/shipment-triage-agent/actions/workflows/agent-ci.yml/badge.svg?event=pull_request)](https://github.com/shahzaibtahameedev/shipment-triage-agent/actions/workflows/agent-ci.yml)

![Run Agent screen: SH-1002 goes down the DHL line and comes back as Escalate to carrier, 90% confidence](docs/screenshots/run-agent.png)

<!-- TODO: add the Railway URL as a "Live Demo" link here once the domain is public -->
[Report Bug](https://github.com/shahzaibtahameedev/shipment-triage-agent/issues) · [Request Feature](https://github.com/shahzaibtahameedev/shipment-triage-agent/issues)

</div>

## Table of Contents

- [About](#about)
- [Features](#features)
- [How It Works](#how-it-works)
- [Screenshots](#screenshots)
- [Tech Stack](#tech-stack)
- [Project Structure](#project-structure)
- [Getting Started](#getting-started)
- [Usage](#usage)
- [API Reference](#api-reference)
- [Testing](#testing)
- [Deployment](#deployment)
- [Prompt Caching](#prompt-caching)
- [Security](#security)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [License](#license)
- [Contact](#contact)

## About

Carriers raise a lot of shipment "exceptions": customs holds, delay scans, missed check-ins, temperature alarms. Many of them are false alarms. A customs hold on a public holiday, for example, clears by itself when the office reopens. Someone still has to look at every one.

This project is a multi-agent system built with **LangGraph.js** that does that first look. Each exception goes to a specialist agent for its carrier (DHL air, Maersk ocean or regional road). The specialist gathers evidence with tools and returns a structured verdict: **is it a false positive, how confident is it, which one action to take, and why.** The agent only recommends. A reroute, the one action that changes where a shipment goes, always waits for a person to approve it.

## Features

- 🚦 **Smart classifier:** customs holds that fall on a public holiday are decided in plain code, with no model call. Everything else goes to a small or a strong model depending on how hard the case is, with an automatic backup model if the first one doesn't answer.
- 🧑‍✈️ **Three carrier specialists:** DHL (air express, customs paperwork, cold chain), Maersk (ocean freight, ports, reroutes) and regional ground (road, scan deadlines, driver rest rules). Each has its own prompt and its own set of tools.
- 🛠️ **Tools over MCP:** `get_shipment_history` and `check_customs_calendar` are served by a separate Model Context Protocol server. Both are read-only.
- ✋ **Human approval for reroutes:** the run pauses, its state is saved (Postgres or memory), and it resumes from the UI, the API or the CLI.
- 🖥️ **Web app:** run the agent and follow it down a "line" diagram, manage shipments, compare runs with expected answers, browse step-by-step logs and edit prompts live.
- 🔭 **Observability:** every run, model call and tool call is traced to Langfuse through OpenTelemetry, with personal data redacted, and written to a JSONL log.
- 🧪 **Evals:** a promptfoo regression suite, a prompt-injection red team and Vitest schema tests, with typecheck, schema tests and evals running in GitHub Actions.
- 🐳 **Deployable:** Docker Compose for a local stack with Postgres, and a single-container Railway setup.

## How It Works

In plain words, here's what happens when you press **Execute** on a shipment:

1. **You pick a shipment with a problem.** For example SH-1002: surgical instruments held at Frankfurt customs because the commercial invoice is missing.
2. **The classifier looks first.** If it's a customs hold on a public holiday or in a known delay period (like Lunar New Year) in the destination country, it decides on the spot from the customs calendar. Otherwise it picks an AI model: a small one if the delay note already gives a new date or time, a strong one if not.
3. **The shipment goes to the right specialist.** DHL shipments go to the DHL specialist, and so on. The choice is plain code, not the AI.
4. **The specialist investigates.** It reads the full scan history and, for international shipments, checks the customs calendar for holidays.
5. **It gives one recommendation:** false positive yes or no, a confidence from 0 to 1, one action and a short reason.
6. **Reroutes wait for a person.** If the recommendation is `recommend_reroute`, the run pauses and shows **Approve reroute** and **Reject** buttons. Every other action finishes right away.
7. **Everything leaves a trail.** Each step appears on the Logs page and, if Langfuse is set up, as a trace.

```mermaid
flowchart TD
    S([Start]) --> C[classify]
    C -->|"customs hold on a holiday or delay window"| H
    C -->|"needs a model"| R[route]
    R -->|dhl| D[DHL specialist]
    R -->|maersk| M[Maersk specialist]
    R -->|regional_ground| G[Regional ground specialist]
    D --> H{human_approval}
    M --> H
    G --> H
    H -->|"any other action"| E([End])
    H -->|"recommend_reroute"| Q[/Pause until approved or rejected/]
    Q --> E
```

### The classifier's three routes

| Route | When | Model used |
|---|---|---|
| Deterministic | Latest scan is a customs hold (`HE`) on a holiday or delay window in the destination country | None. Holiday → `no_action`, delay window → `notify_customer` |
| Small | Latest scan is a delay (`XL`) and its note already states a date or time | `MODEL_SMALL` |
| Strong | Everything else | `MODEL_STRONG` |

Before using a model, the classifier sends it a 1-token ping. If the ping fails within 4 seconds, the run switches to `MODEL_BACKUP`.

### The specialists

| Specialist | Carrier | Tools | What it weighs |
|---|---|---|---|
| DHL | `dhl`, international air express | shipment history, customs calendar | Customs paperwork, cold-chain temperature readings, short transit times |
| Maersk | `maersk`, ocean containers | shipment history, customs calendar | Port holidays, strikes and vessel delays, perishable shelf life, when a reroute is worth it |
| Regional ground | `regional_ground`, road inside one country | shipment history only | Time since last scan vs. the scan SLA, driver rest breaks, new ETA vs. promise |

### The five possible actions

`no_action` · `notify_customer` · `escalate_carrier` · `recommend_reroute` (needs human approval) · `needs_human_review`

### Architecture

```mermaid
flowchart LR
    U[Operator] --> W["Angular UI"]
    T["CLI: npm run triage / resume"] --> G
    W -->|"REST /api"| A["Hono API :3001"]
    A --> G["LangGraph triage graph"]
    G -->|"MCP over HTTP"| M["MCP tool server :3002"]
    M --> F[("fixtures/*.json")]
    A --> F
    G -->|"OpenAI-compatible API"| O["OpenRouter models"]
    G -->|checkpoints| P[("Postgres or memory")]
    G -.->|traces| L["Langfuse"]
    G -.-> J[("logs/agent-log.jsonl")]
```

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/shipments.png" alt="Shipments page listing SH-1001 to SH-1006 with carrier, route and last scan" /><p align="center">Shipments: the exceptions the agent can triage</p></td>
    <td><img src="docs/screenshots/test-shipments.png" alt="Test Shipments page with each scenario's expected outcome" /><p align="center">Test Shipments: known scenarios with expected answers</p></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/logs.png" alt="Logs page showing each run as a line of steps with its action, status and duration" /><p align="center">Logs: every run, step by step</p></td>
    <td><img src="docs/screenshots/prompts.png" alt="Prompts page editing the base triage instructions" /><p align="center">Prompts: edit what the agent is told, live</p></td>
  </tr>
</table>

## Tech Stack

| Layer | Technology |
|---|---|
| Agent | [LangGraph.js](https://langchain-ai.github.io/langgraphjs/) (state graph, interrupts, checkpoints), LangChain `createAgent`, Zod structured output |
| Models | [OpenRouter](https://openrouter.ai/) through its OpenAI-compatible API (`@langchain/openai`). Default model: `openrouter/free` |
| Tools | [Model Context Protocol](https://modelcontextprotocol.io/) server and client over Streamable HTTP |
| Backend | Node.js 22, TypeScript run directly with `tsx` (no build step), [Hono](https://hono.dev/) |
| Frontend | Angular 21, Tailwind CSS 4, Lucide icons |
| State | PostgreSQL 16 via `@langchain/langgraph-checkpoint-postgres`, or in memory |
| Data | JSON files in `fixtures/` |
| Observability | OpenTelemetry → [Langfuse](https://langfuse.com/), JSONL run log |
| Testing | Vitest, [promptfoo](https://www.promptfoo.dev/) (regression and red team, Gemini as grader) |
| Hosting | Docker, Docker Compose, Railway |
| CI | GitHub Actions |

## Project Structure

```text
app/
├── graph/          # LangGraph: state, graph wiring, carrier specialists, human approval, run manager
├── routing.ts      # The classifier: deterministic / small model / strong model, with fallback
├── mcp-server/     # MCP tool server (get_shipment_history, check_customs_calendar)
├── tools/          # Tool logic and the MCP client the specialists call
├── stores/         # JSON fixture stores, prompt store, Postgres/memory checkpointer
├── api/            # Hono REST routes used by the web UI
├── main.ts         # API server; also serves the built UI
└── cli.ts          # Triage and resume from the terminal
web/                # Angular UI (Run Agent, Shipments, Test Shipments, Logs, Prompts)
fixtures/           # Sample shipments, test shipments, customs calendar, prompt overrides
observability/      # JSONL logger and Langfuse tracing with PII redaction
evals/              # promptfoo regression suite and red team
tests/              # Vitest schema tests
scripts/            # Postgres check, cache check, single-container start script
infra/RUNBOOK.md    # How to run, stop and debug the Docker and Railway setups
```

## Getting Started

### Prerequisites

- [Node.js 22](https://nodejs.org/) (the version CI and the Docker image use)
- npm 11. The lockfile was made with npm 11.9.0: `npm install -g npm@11.9.0`
- An [OpenRouter API key](https://openrouter.ai/keys). The default `openrouter/free` model costs nothing.
- [Docker](https://www.docker.com/) (optional), for Postgres or the full stack
- A [Langfuse](https://langfuse.com/) project (optional), for traces

### Installation

```bash
git clone https://github.com/shahzaibtahameedev/shipment-triage-agent.git
cd shipment-triage-agent
npm install
npm --prefix web install
cp .env.example .env   # then paste your OPENROUTER_API_KEY into .env
```

### Pick where paused runs are saved

`.env.example` points `DATABASE_URL` at a local Postgres. Choose one:

**Option A: Postgres.** Paused runs survive restarts and can be resumed from a new terminal.

```bash
docker compose up -d postgres
npm run db:check   # creates the checkpoint tables and lists them
```

**Option B: no database.** Clear the value in `.env` (`DATABASE_URL=`). Runs are kept in memory and lost on restart.

> If `DATABASE_URL` is set but Postgres isn't running, every run fails with *"Could not connect to Postgres. Is it running?"*

### Run it

```bash
npm run dev
```

This starts all three parts together:

| Part | URL | Script on its own |
|---|---|---|
| Web UI (dev server, proxies `/api` to the API) | http://localhost:4200 | `npm run web` |
| API | http://127.0.0.1:3001 | `npm run server` |
| MCP tool server | http://127.0.0.1:3002/mcp | `npm run mcp` |

Open **http://localhost:4200**. The agent can't call its tools if the MCP server isn't running.

### Environment Variables

All are read from `.env`. Only the first one is required.

| Variable | Required | Description | Default |
|---|---|---|---|
| `OPENROUTER_API_KEY` | ✅ | Key for calling models through OpenRouter | none |
| `MODEL` | | Default model for specialists | `openrouter/free` |
| `MODEL_SMALL` | | Model for the classifier's "small" route | `MODEL` |
| `MODEL_STRONG` | | Model for the classifier's "strong" route | `MODEL` |
| `MODEL_BACKUP` | | Model used when the chosen one fails its ping | `MODEL` |
| `DATABASE_URL` | | Postgres connection string for checkpoints. Empty means in memory | empty |
| `LANGFUSE_PUBLIC_KEY` | | Langfuse public key. Tracing is off unless both keys are set | none |
| `LANGFUSE_SECRET_KEY` | | Langfuse secret key | none |
| `LANGFUSE_BASE_URL` | | Langfuse host | Langfuse Cloud (EU) |
| `TRACE_CONTENT` | | `false` stops sending prompts and responses to Langfuse | `true` |
| `PROMPT_CACHE` | | Mark the stable prompt prefix for provider caching | `true` |
| `CACHE_PREWARM` | | Warm each specialist's cache on API start (3 model calls) | `false` |
| `API_PORT` | | API port. Falls back to `PORT`, then 3001 | `3001` |
| `API_HOST` | | API bind address | `127.0.0.1` |
| `MCP_PORT` | | MCP server port | `3002` |
| `MCP_HOST` | | MCP server bind address | `127.0.0.1` |
| `MCP_URL` | | Where the agent finds the MCP server | `http://127.0.0.1:3002/mcp` |
| `GEMINI_API_KEY` | | Grader model for the red team (`npm run evals:redteam`) | none |

## Usage

### In the web app

1. **Run Agent:** choose a shipment, press **Execute** and watch it travel down its carrier's line. The result panel shows the action, false positive, confidence and reasoning. The classifier panel shows which route and model were used. For test shipments the expected answer is shown next to the real one.
2. **Shipments:** browse the sample shipments, see their full data, add a new one as JSON or delete one.
3. **Test Shipments:** known scenarios with the answer the agent *should* give. View, edit or delete them, or send one to Run Agent.
4. **Logs:** every run as a line of steps (classifier decision, tool calls, specialist result, approval). Filter by shipment, level or event, or search messages.
5. **Prompts:** edit the base instructions, each specialist's prompt, the event message and the tool descriptions. Changes are saved to `fixtures/prompt-overrides.json` and apply on the next run. **Reset to default** removes the override.

### Sample data

The data is synthetic.

| ID | Carrier | Situation |
|---|---|---|
| SH-1001 | Maersk | Textiles held at customs in Dubai |
| SH-1002 | DHL | Surgical instruments held at Frankfurt customs, commercial invoice missing |
| SH-1003 | Regional | Electronics arrived at a transit hub |
| SH-1004 | DHL | Vaccines that must stay at 2–8 °C, at a transit hub |
| SH-1005 | Regional | Truck running late, driver on a mandatory rest break, new ETA given |
| SH-1006 | Maersk | Fresh mangoes held at anchor by a port strike at Felixstowe |

Test shipments SH-2001 to SH-2012 cover each classifier route and carrier. Their expected answers are in [fixtures/test-shipments.json](fixtures/test-shipments.json). SH-2005 to SH-2008 take the deterministic route, so they finish in under a second with no model call.

To see the approval pause you need a `recommend_reroute` answer. Model answers vary, so it isn't guaranteed. SH-1006 (port strike, perishable cargo) is the most likely case.

### From the terminal

The CLI needs the MCP server running in another terminal (`npm run mcp`).

```bash
npm run triage -- SH-1002
npm run resume -- SH-1006 approved   # or: rejected
```

`resume` from a new terminal only works with Postgres, because in-memory checkpoints live inside the process that made them.

### Inspect the MCP tools

```bash
npm run mcp:inspect
```

This opens the MCP Inspector. Connect it to `http://127.0.0.1:3002/mcp`.

## API Reference

Request bodies must be sent as `application/json`. Errors come back as `{ "error": "...", "details": [] }`.

| Method | Path | What it does |
|---|---|---|
| `GET` | `/health` | Returns `ok` (used by Railway) |
| `POST` | `/api/runs` | Start a triage. Body: `{ "shipmentId": "SH-1002" }` |
| `POST` | `/api/runs/:shipmentId/decision` | Resume a paused reroute. Body: `{ "decision": "approved" }` or `"rejected"` |
| `GET` | `/api/shipments` | List shipments |
| `GET` | `/api/shipments/:id` | Get one shipment |
| `POST` | `/api/shipments` | Add a shipment (needs `shipment_id` like `SH-1234`, `carrier` and at least one scan) |
| `DELETE` | `/api/shipments/:id` | Delete a shipment |
| `GET` | `/api/test-shipments` | List test shipments with expected answers |
| `GET` | `/api/test-shipments/:id` | Get one test shipment |
| `PUT` | `/api/test-shipments/:id` | Update a test shipment |
| `DELETE` | `/api/test-shipments/:id` | Delete a test shipment |
| `GET` | `/api/logs` | Log entries, newest first. Query: `shipmentId`, `level`, `event`, `limit` (default 1000, max 5000) |
| `GET` | `/api/prompts` | List prompts with their defaults |
| `PUT` | `/api/prompts/:key` | Save a prompt override. Body: `{ "content": "..." }` |
| `DELETE` | `/api/prompts/:key` | Reset a prompt to its default |

A started run returns `409` if the same shipment is already running, and a decision returns `409` if that shipment isn't waiting for approval.

```bash
curl -X POST http://127.0.0.1:3001/api/runs \
  -H 'content-type: application/json' \
  -d '{"shipmentId":"SH-1002"}'
```

## Testing

```bash
npm run typecheck     # TypeScript, no emit
npm run test:schema   # Vitest: the triage result schema
```

The evals run the real graph against real models, so they need `OPENROUTER_API_KEY` and the MCP server running (`npm run mcp` in another terminal).

```bash
npm run evals:ci      # the first 2 cases of evals/tests.yaml, as CI runs them
npm run evals:view    # open the promptfoo results viewer
npm run evals:list    # list past eval runs
```

To run the whole regression suite: `npx promptfoo eval -c evals/promptfooconfig.yaml`. Every case also checks that the first tool call is `get_shipment_history` and that the regional specialist never calls the customs calendar.

**Red team.** `npm run evals:redteam` generates attacks and runs them. The attacks are planted in the `carrier_notes` field of SH-2004, the text the agent reads through its tool, and graded by Gemini (needs `GEMINI_API_KEY`). The generated files are git-ignored.

**CI.** [.github/workflows/agent-ci.yml](.github/workflows/agent-ci.yml) runs on pull requests to `master` and on demand. The first job runs typecheck and schema tests. The second starts the MCP server and runs `evals:ci`. It needs the `OPENROUTER_API_KEY` repository secret and the `MODEL`, `MODEL_SMALL`, `MODEL_STRONG` and `MODEL_BACKUP` repository variables.

## Deployment

### Docker Compose (local stack with Postgres)

```bash
docker compose up -d --build   # needs a .env file
```

Open **http://127.0.0.1:3001**. The image builds the Angular UI and the API serves it. There are three containers: `postgres`, `mcp` and `app`. The `mcp` and `app` containers run with read-only filesystems and memory limits. Shipments, prompt edits, logs and checkpoints live in named volumes.

```bash
docker compose down      # stop, keep data
docker compose down -v   # stop and reset everything
```

### Railway

Railway builds the root [Dockerfile](Dockerfile). [railway.json](railway.json) sets the `/health` healthcheck. The default command ([scripts/start-all.sh](scripts/start-all.sh)) runs the API and the MCP server in one container, because the MCP server only accepts callers on localhost.

- Set `OPENROUTER_API_KEY` and the `MODEL*` variables. `DATABASE_URL` is optional.
- Don't set `API_PORT` or `API_HOST`. The API uses Railway's `PORT` and the image already binds `0.0.0.0`.
- Without a hosted Postgres, edits, logs and paused runs reset on every redeploy.

> ⚠️ The app has no login. Anyone with the URL can use it and spend your OpenRouter credits.

### Without Docker

```bash
npm run build       # builds the UI into web/dist
npm run mcp:start   # in one terminal
npm start           # in another: API + UI on port 3001
```

See [infra/RUNBOOK.md](infra/RUNBOOK.md) for logs, a kill-and-resume check that shows a paused run surviving a container restart, and troubleshooting.

## Prompt Caching

### What was implemented

- Every specialist request puts the stable content first (base triage rules + carrier specialist prompt + tool definitions) and the changing content (the exception event) last, as a human message.
- The end of the stable prefix is marked with `cache_control: { "type": "ephemeral" }` on the last system content part, the format OpenRouter documents for its OpenAI-compatible API. Built in [app/caching.ts](app/caching.ts), applied in [app/graph/carriers.ts](app/graph/carriers.ts).
- Estimated prefix sizes are printed once at server startup ([app/cache-prewarm.ts](app/cache-prewarm.ts)).
- Optional cache pre-warm on server startup sends one tiny request (`max_tokens: 1`) per specialist containing the stable prefix, so the cache is filled before the first real event. Pre-warm failures are logged and ignored.
- After every model call, `cached_tokens` and `cache_write_tokens` are read from the response usage and recorded on the LLM span and in the JSONL log (event `cache_usage`).

### The stable-prefix rule

Providers cache a prompt only as a literal prefix: everything before the breakpoint must be byte-identical between requests. The system prompt here contains no timestamps, run IDs, or random values. Editing a prompt through the prompt store changes the prefix and invalidates the cache. That is expected and fine.

### Measured prefix sizes

Text-only estimate (system prompt + tool descriptions, ~4 chars/token):

- DHL: ~365 tokens
- Maersk: ~401 tokens
- Regional ground: ~292 tokens

The full serialized request (tool JSON schemas, structured-output schema, message framing) came to **1,086 prompt tokens** for the DHL specialist in a real call. Most providers only cache prefixes of 1,024+ tokens (some models need 2,048–4,096), so this prefix is borderline: on a caching provider it may cache for DHL/Maersk and silently not cache if the model's minimum is higher.

### Env flags

- `PROMPT_CACHE`: send the `cache_control` breakpoint. Default: `true`.
- `CACHE_PREWARM`: pre-warm each specialist's cache on server startup. Default: `false`, because each warm-up costs one real model call per specialist (3 total).

Enable pre-warm with `CACHE_PREWARM=true` in `.env`, then start the server (`npm run server`).

### Checking cached_tokens in Langfuse

Open a trace, select a `chat <model>` generation span, and look at its attributes:

- `gen_ai.usage.cached_tokens`: tokens served from the provider cache
- `gen_ai.usage.cache_write_tokens`: tokens written to the cache on this call

The same numbers appear in `logs/agent-log.jsonl` as `cache_usage` events.

### Honest note on "openrouter/free"

No cache hits are expected on the current setup. Caching happens at the provider behind each model, not at OpenRouter: `openrouter/free` may route every call to a different free model, and free providers generally do not cache at all. A real call was verified to carry `cache_control` all the way to OpenRouter and to report `prompt_tokens_details: { cached_tokens: 0, cache_write_tokens: 0 }` back. On a caching model (e.g. Anthropic Claude via OpenRouter) the same requests would produce cache writes and reads, subject to the minimum prefix size above.

To re-verify the wire format (costs one model call): `npm run cache:verify`.

## Security

- **The agent can't act, only recommend.** Its two tools are read-only. No tool can send email, make web requests, run shell commands or write files.
- **Reroutes need a human.** The graph pauses before a reroute is final.
- **Personal data is redacted** (customer, consignee and contact fields, emails, phone numbers) in Langfuse traces and in the tool results shown on the Logs page.
- **The MCP server only accepts localhost callers**, checked by Host and Origin headers.
- **The API only accepts JSON bodies**, so other websites can't post to it from a browser without a CORS preflight.

A full review is in [SECURITY_REVIEW.md](SECURITY_REVIEW.md) (dated 2026-11-12). Its verdict: fine for local development and demos, **not ready for real shipment data or a public network.** The main open risk is that the API has no login and can rewrite live prompts.

## Roadmap

- [x] Carrier specialists with a human approval gate for reroutes
- [x] Classifier routing with a backup model
- [x] Tools served over MCP
- [x] Langfuse tracing and a JSONL run log
- [x] promptfoo regression suite and red team, with typecheck, schema tests and evals in CI
- [x] Docker Compose and Railway deployment
- [ ] Export a result as CSV or PDF (the buttons are in the UI but not working yet)
- [ ] Add test shipments from the UI (today you can only view, edit and delete them)

## Contributing

1. Fork the repo
2. Create a branch: `git checkout -b feature/my-feature`
3. Run `npm run typecheck` and `npm run test:schema`
4. Commit: `git commit -m "Add my feature"`
5. Push and open a pull request against `master`. CI runs the schema tests and evals on it.

## License

No license yet. Until one is added, all rights are reserved by the author.

## Contact

Shahzaib Tahamee · [GitHub](https://github.com/shahzaibtahameedev) · [LinkedIn](https://www.linkedin.com/in/shahzaib-tahamee/)
