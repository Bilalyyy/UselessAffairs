# Target architecture

The package declares Vapor, Leaf, Fluent and FluentSQLiteDriver. The read-only register and an offline investigation are implemented. SQLite checkpoints support local recovery. An optional OpenRouter adapter supports a connected Sprite. Live connector verification and scheduled execution remain pending. See the [engineering standards](ENGINEERING.md) for layers, ports, adapters and security controls.

## Investigation agent

The `Investigations` feature keeps `InvestigateCommand` in Controller/CLI. The composition root provides sample cases and a `RunInvestigation` use case. Application owns the `InvestigationPlanner` port, the allowed transitions and the deterministic counting tool. Data supplies the offline and OpenRouter planners. The planner receives the question, aggregate evidence and a refreshed budget with the resource policy. The counting tool processes the full list locally. The `InvestigationStore` port isolates the use case from Fluent.

### Mission boundaries

A case freezes its question, source, observations and method. The method selects an `InvestigationMission` in Application. A mission defines admissible transitions, local computations, aggregate facts and guidance. The offline planner follows its ordered preferences. The OpenRouter adapter translates the offered actions into tool schemas and checks the returned selection. Neither the runner nor the provider adapter needs dataset-specific logic.

The frequency method counts categorical observations, including tied leaders. The hyphen method tests a spelling rule. Extending the set of questions that use either method requires only another source and case. A new method needs a mission implementation, registration, any new typed actions and evidence, presentation and tests. Legacy snapshots without a method use the original hyphen method.

### Decision policy

For free questions, `QuestionSnapshot` derives a stable case identifier from the normalized question and ordered observations using SHA-256. Connected cases also distinguish the model. The first checkpoint records the verdict, public reason and ordered tool list. Application validates the plan against the available methods and their prerequisites. Refusal, clarification, missing observations and unsupported methods end the case at intake. A revised submission gets its own history.

On resume, the stored assessment selects the mission and restricts subsequent actions. The agent can skip a redundant comparison when inspection finds no typographic hyphens. Intake counts toward the step and model budgets. Only executed computations consume local tool calls.

Application builds an `InvestigationPlan` for each decision. The planner sees the question, review status, aggregate evidence, budget and eligible actions. It chooses one action. Application validates the choice before invoking any local tool. The store checks that the new journal extends the exact committed history by one legal transition.

| Action | Effect and eligibility |
| --- | --- |
| `tallyCategories` | Count observations per category for a frequency investigation. |
| `inspectNames` | Count names containing U+2010 or U+2011 once, before or after the baseline. Skip optional inspection when it would displace the baseline. |
| `countHyphens` | Establish the ASCII ranking once. Preserve ties. |
| `compareHyphens` | Recalculate including both typographic hyphens after the baseline, unless inspection already excluded them. |
| `conclude` | Confirm the baseline. A challenged result requires a clean inspection or unchanged leaders after comparison. |
| `withhold` | Close without awarding the title if leaders changed or an identified ambiguity remains unresolved in a challenged case. |

The final available step is reserved for a verdict when one is admissible. A changed set of leaders rules out confirmation. A changed maximum alone does not. The offline planner uses deterministic preferences. OpenRouter may choose a different admissible path based on the same observations.

### Local recovery guarantees

The private `investigations` table uses a stable case ID as its primary key. The first acquisition freezes the case including any objection. The progress column contains an ordered journal of typed steps and their evidence. The original pending, counted and completed JSON representations are decoded into equivalent histories. Subsequent checkpoints write the new format. New cases require distinct IDs.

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

The startup configuration injects a planner factory into the CLI. Only an explicit `--openrouter owner/model:free` selects the network adapter. The launcher supplies `MUA_SPRITE_DISCOVERY` for that process. The adapter accepts connected discovery records on `sprite.internal/v1/gateway/`, derives the chat completions path from the gateway and usage example, and never executes example code. Redirects are disabled. Status errors omit the URL and response body.

Each decision exposes all eligible functions within the current budget. [Tool calls](https://openrouter.ai/docs/guides/features/tool-calling) must contain exactly one function. Only `assessQuestion` accepts structured arguments (`verdict`, `reason`, `tools`). All subsequent calls require an empty argument object. The adapter rejects truncated output, unexpected actions, malformed usage, nonzero charges and oversized responses. Application independently checks transitions. The operator still selects the case. The planner selects its investigative actions.

Each connected case allows 16,384 tokens per case and reserves 4,096 per attempt. The request is capped at 3,072 UTF-8 bytes, with 256 output tokens and a 64 KiB response limit. Input bytes are a conservative size check, not an exact provider token count. Successful calls settle against reported total tokens. A failed or ambiguous response retains the reservation. No automatic retry is issued.

The adapter requires a free model variant and sets [provider routing](https://openrouter.ai/docs/guides/routing/provider-selection) maximum prompt, completion and request prices to zero. Provider fallback is disabled. The request timeout is bounded by the remaining execution window and the per-call limit. A provider-side quota or pricing mismatch stops the case. These controls do not limit separate Sprite infrastructure charges.
