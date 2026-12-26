# Ministry of Useless Affairs

*Solving problems nobody has.*

A fictional institution created for satire. The current Swift application serves a read-only register of the 20 most recently published decrees at `/`. A new database has no entries. The investigation CLI runs a synthetic case offline by default and supports an opt-in OpenRouter planner on Sprites 2. Publication is not yet implemented.

## Local development

Use Swift 6.3 or later. Run these commands from the package root so Vapor can locate the templates, assets and database.

```sh
swift build
swift run UselessAffairs migrate --yes
swift run UselessAffairs serve
```

Open [the register](http://127.0.0.1:8080/). Apply pending migrations before starting the server after a schema change. Local state lives in `runtime/data/ministry.sqlite`. The application leaves the Vapor starter database untouched.

Run `swift test` to exercise the register and investigation recovery against isolated SQLite databases. Tests require no external services or credentials.

## Start or resume an offline investigation

Run the migrations first, including when upgrading an existing installation. To observe a checkpoint on a fresh database, run the following commands in order.

```sh
swift run UselessAffairs migrate --yes
swift run UselessAffairs investigate --one-step
swift run UselessAffairs investigate
swift run UselessAffairs investigate
```

1. The first investigation command counts ASCII hyphens in synthetic municipality names and saves the ranking.
2. The second restores the ranking and concludes the case. Both leaders have two hyphens each.
3. The third reads the completed case without calling the planner or counting again.

Without `--one-step`, the command runs all remaining steps. The output marks each step as `committed` or `restored`. The sample has a stable ID, `municipal-hyphens-sample-v1`. Subsequent invocations retain its original input snapshot. No model credentials are needed.

The two-step limit applies across runs. After an abrupt exit, an active lease may delay recovery for up to 60 seconds. Rerun the command after expiry. Only committed steps are guaranteed to survive. The command does not publish a decree, and HTTP requests cannot start investigations.

### Execution limits

Limits are ceilings. The agent should finish as soon as the evidence is sufficient. The defaults in `InvestigationLimits` allow 15 minutes per invocation and 5 minutes per planner call, capped by the remaining execution time. The offline case allows two validated steps and one counting tool call. Its model allowance is zero tokens and zero dollars.

A heartbeat extends the lease every 20 seconds during a long step. A timeout stops new work and leaves the last committed checkpoint available. An exhausted case budget carries over to the next invocation. See [lease and budget enforcement](docs/ARCHITECTURE.md#lease-and-budget-enforcement).

## Optional OpenRouter planner on Sprites 2

The [Fly connector](https://docs.fly.io/sprites/sprites-2/connectors) must already be connected and scoped to this Sprite and the OpenRouter chat completions endpoint. Keep credentials in the connector. Choose an explicit [tool-capable model](https://openrouter.ai/models?supported_parameters=tools) with an ID ending in `:free`. No default model or paid fallback is configured.

From the package root **inside the Sprite**, with migrations applied, set `MUA_MODEL` to the chosen model ID. For a SwiftPM release build, run:

```sh
export MUA_EXECUTABLE=./.build/release/UselessAffairs
Scripts/investigate-openrouter "${MUA_MODEL:?Set a tool-capable owner/model:free ID}" --one-step
Scripts/investigate-openrouter "$MUA_MODEL"
```

The script defaults to `./UselessAffairs` for a staged binary. It runs `sprite-env connectors find openrouter` on each invocation and passes the discovery JSON to the CLI via a process-local environment variable. Never log or commit discovery output. The command exits on discovery failure, a rejected route, exhausted allowance or an invalid response. It does not retry with another model.

Each model ID has its own persistent sample case, distinct from the offline case. Reuse the same model to resume. The planner receives the question and a summary of any computed evidence. The counting tool runs locally. No decree is published. See [connector and cost controls](docs/ARCHITECTURE.md#connector-and-cost-controls) for limits and failure handling.

## Optional Docker Compose setup

```sh
docker compose build app
docker compose run --rm migrate
docker compose up app
```

The server and migration commands share a named volume. This database is separate from the local Swift database.

## Documentation

- [Project brief](docs/PROJECT_BRIEF.md)
- [Target architecture](docs/ARCHITECTURE.md)
- [Engineering standards](docs/ENGINEERING.md)
