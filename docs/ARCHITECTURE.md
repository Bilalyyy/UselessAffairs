# Target architecture

The package declares Vapor, Leaf, Fluent and FluentSQLiteDriver. The read-only register and an offline investigation are implemented. Scheduled execution, durable case recovery and model access remain design targets. See the [engineering standards](ENGINEERING.md) for layers, ports, adapters and security controls.

## Current offline agent

The `Investigations` feature keeps `InvestigateCommand` in Controller/CLI. The composition root injects a synthetic case and a `RunInvestigation` use case. Application owns the `InvestigationPlanner` port, the allowed transitions and the deterministic counting tool. Data supplies the offline planner. The planner receives only the question and any computed ranking. The counting tool processes the full list locally. All evidence and action history are scoped to one invocation.

## One executable, two commands

Run one Swift project on a [Sprite 2 with a durable root disk](https://docs.fly.io/sprites/sprites-2/disks). Verify persistence across sleep, restart and cold shutdown. Keep the deployment self-contained, with no secondary Machine or PostgreSQL server.

- `serve` runs an [HTTP service that wakes on demand](https://docs.fly.io/sprites/concepts/services). Vapor, Leaf and Tailwind present cases, decrees, revisions, evidence and history. Public requests cannot start an investigation or invoke a model.
- `investigate` runs once per scheduled wake through [Fly Automations](https://docs.fly.io/sprites/sprites-2/automations), with a timeout and `sleep_if_woken`. Resume an open case first, otherwise select an eligible mission. Exit when no work is available. The agent needs no continuously running process.

The [frontend and backend contract](ENGINEERING.md#frontend-and-backend) separates templates and assets from Swift controllers. View controllers render Leaf using dedicated view models. Action controllers have separate routes and never render views. The public interface exposes read-only pages and reserves case operations for the CLI.

## Decision cycle

1. Acquire an expiring case lease in a transaction. Load the current step, any appeal, source versions and remaining budget.
2. Offer the model only the tools allowed at this step. Treat external content as untrusted data. Validate the tool name, schema, arguments, scope and limits before execution.
3. Swift tools retrieve approved sources and run deterministic calculations. Check results and trace every figure to its inputs and rule.
4. Record the action, validated arguments, result, provenance, timestamp, usage and new state. Reassess until the agent issues a decree, explicitly pauses or reaches a limit. An appeal opens a revision linked to the previous decree.
5. Resume from the last confirmed checkpoint after interruption. Use a unique key per case, revision and step to prevent duplicates. Check lease ownership before writing. Reconcile uncertain external calls before any billable retry.

Separate orchestration, model access, tools, persistence and rendering. Share services where needed. Keep interfaces small and test with a simulated model.

## Local state

Use `runtime/data/ministry.sqlite` for Fluent, `runtime/sources/` for snapshots, `runtime/logs/` for sanitized technical logs and `runtime/backups/` for backups. Both commands must resolve the same persistent paths outside Public/. Keep the case history in the database.

Coordinate migrations before concurrent access. Keep transactions short and perform network calls outside them. Serialize writes and configure a SQLite busy timeout as needed. Account for WAL and SHM files. Use a consistent SQLite backup and test restoration.

## Connector and cost controls

Restrict the [OpenRouter API key connector](https://docs.fly.io/sprites/api/2026-12-01/connectors/create-an-api-key-connector) to the Sprite and required endpoints. Follow the [connector documentation](https://docs.fly.io/sprites/sprites-2/connectors). Inside the Sprite, run `sprite-env connectors find openrouter`, follow `usage_snippet` and use the returned `gateway_base_url`. Keep plaintext keys out of the repository and Sprite. Never set the Authorization header manually.

The model must support tool calls. Validate each request before execution. Enforce per-case limits on steps, calls, tokens, elapsed time, spending and retries across all wakes. Stop cleanly when a quota is exhausted. Disable automatic paid fallback and send only the public data needed for the current task.
