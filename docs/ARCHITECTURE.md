# Target architecture

The package declares Vapor, Leaf, Fluent and FluentSQLiteDriver. The read-only register and an offline investigation are implemented. SQLite checkpoints support local recovery. Scheduled execution and model access remain design targets. See the [engineering standards](ENGINEERING.md) for layers, ports, adapters and security controls.

## Current offline agent

The `Investigations` feature keeps `InvestigateCommand` in Controller/CLI. The composition root injects a synthetic case and a `RunInvestigation` use case. Application owns the `InvestigationPlanner` port, the allowed transitions and the deterministic counting tool. Data supplies the offline planner. The planner receives the question, any computed ranking and a refreshed budget with the resource policy. The counting tool processes the full list locally. The `InvestigationStore` port isolates the use case from Fluent.

### Local recovery guarantees

The private `investigations` table uses a stable case ID as its primary key. The first acquisition freezes the question, source and names. A single tagged value represents pending, counted with evidence, or completed with evidence. This linear workflow derives its action history and consumed steps from the saved state. New cases require distinct IDs. Changes to the persisted state encoding require a migration.

A short SQLite transaction acquires a 60-second lease with a unique ownership token. Planning and computation run outside the transaction. Each successful transition checks ownership, expiry and step order before committing the evidence and state together. A checkpoint renews the lease. Completion clears it atomically. A pause or handled error releases it by token. After a crash another invocation can take over after expiry. Completed cases require no lease or planner calls.

Transient SQLite contention triggers up to five retries of the database transaction with exponential backoff. The retry loop never invokes the planner or tools. A crash before commit can repeat an unfinished action. The current tool is a pure local calculation. External side effects will require their own idempotency and reconciliation guarantees.

### Lease and budget enforcement

During each step a structured child task renews the lease every third of its lifetime (20 seconds by default). Renewal checks the current token and expiry inside a transaction. A stale worker cannot revive an expired lease. Loss of ownership cancels pending work. Renewal stops before committing the checkpoint, which validates ownership again.

A monotonic clock tracks a 15-minute execution window across steps. Each planner call has at most five minutes within that window. The first deadline to expire triggers cooperative cancellation. A late decision cannot start a tool or commit a result. Cleanup and in-flight database transactions may finish after the deadline. Provider adapters must also enforce request timeouts and propagate cancellation.

The planner receives maximum and remaining durations, steps, tool calls, tokens and cost. Limits never require consuming the available capacity. The application stops on a valid conclusion. A new invocation gets a fresh time window. Committed steps and tool calls follow the case across invocations.

The offline adapter declares zero model usage. Before a metered request, the application reserves the adapter's declared upper bound against the case in SQLite. Token counts include input and output. Cost uses integer millionths of a US dollar. Confirmed usage releases unused capacity. An interrupted request with unknown usage retains its reservation. Reported usage above the reservation fails the step. A real provider adapter must independently enforce the reserved maximum before sending a request. Database accounting alone cannot prevent an external charge.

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
