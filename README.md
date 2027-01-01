# Ministry of Useless Affairs

*Solving problems nobody has.*

[![Watch the Minister address the chamber](Public/assets/ministry/briefing.jpg)][briefing]

**[Watch the official ministerial briefing][briefing]** · 1 min 50 sec · English captions and transcript · [Direct MP4][film]

What is the official tone of silence? Follow the Minister’s inquiry from an empty ballot box to a citizen’s appeal. Attendance is voluntary. For now.

[briefing]: https://ministry-of-useless-affairs-canya.sprites.app/briefing
[film]: https://mua-parliament-voices-canya.t3.tigrisfiles.io/parliament/briefing/ministry-of-useless-affairs-d99ac0efd6065f2e.mp4

A fictional institution created for satire. The Swift application serves a register of published decrees at `/decrees`, newest first, five per page. Public ballots and electoral integrity reports are available at `/consultations`. A new database has no entries. The investigation CLI runs a synthetic case offline by default and supports an opt-in OpenRouter planner on Sprites 2. Only completed consultation investigations publish automatically.

## Local development

Use Swift 6.3 or later. Run these commands from the package root so Vapor can locate the templates, assets and database.

```sh
swift build
swift run UselessAffairs migrate --yes
swift run UselessAffairs serve
```

Open [the Ministry homepage](http://127.0.0.1:8080/). Apply pending migrations before starting the server after a schema change. Local state lives in `runtime/data/ministry.sqlite`. The application leaves the Vapor starter database untouched.

Run `swift test` to exercise the register and investigation recovery against isolated SQLite databases. Tests require no external services or credentials.

Run `node --test Tests/Frontend/*.test.mjs` with Node.js 20 or later to check the ballot countdown and the banner’s behavior across page loads, history navigation and storage failures. No npm packages are required.

Run `sh Tests/Scripts/daily-cycle.sh` to exercise the launcher with local stand-ins for the Sprite and the application.

## Register of Decrees

Select a card in [the register](http://127.0.0.1:8080/decrees) to read a decree at its permanent address, `/decrees/<publication-id>`. Each published case links to its electoral report. Use **Older** and **Newer** to browse the archive. The links preserve the publication order as it was when you started browsing. Select **Latest publications** to include any decrees issued since then.

Enter a reference such as `MUA-DEC-42` or keywords from the title or public text. Select **Search** or press **Enter** to submit. A search for `lift waiting` requires both words in the same decree, in any order. The search ignores case and Latin accents and accepts word prefixes of at least three letters. Paging preserves the search. Select **Clear search** to return to the latest publications.

On a decree, **Copy link** copies its permanent address. **Share** opens the device's share menu when available, with email, messaging and social links as a fallback. If clipboard access is blocked, the address is selected for manual copying. With JavaScript disabled, use **Permanent link**.

## Public site address

Set `PUBLIC_SITE_ORIGIN` to the public HTTPS origin, for example `https://ministry.example.org`. For Sprite deployments, set the GitHub Actions variable of the same name before deploying. The HTTP service then emits absolute canonical and Open Graph URLs and serves `/robots.txt` and `/sitemap.xml`. Without a valid origin, canonical links remain relative and both discovery routes are absent. This setting leaves Sprite access controls unchanged.

## The Ministry

[The Ministry](http://127.0.0.1:8080/) describes the appointments, rules of procedure and standing services. Hover over an office or select it with a pointer, touch or keyboard to inspect its technical designation. Model appointments illustrate a possible configuration. The page does not attribute a decree to a particular model.

The latest published case links to its decree and electoral report. The figures come from the same case, even when a newer ballot has opened. Before the first publication, the page shows the number of proposals per round, ballot places and the maximum research allowance per case in Ministerial Dollars. New ballots reserve the entire search allowance for the winner. Deliberations are charged separately.

## Treasury

The [monthly statement](http://127.0.0.1:8080/treasury) reports commitments in Ministerial Dollars (M$), the Ministry’s internal unit of account. Each service belongs to one budget division.

| Division | Service | Charge |
| --- | --- | --- |
| General Administration | Official publication | M$ 250 per decree issued |
| Public Consultation | Electoral administration | M$ 500 per public poll opened |
| Public Consultation | Ballot counting | M$ 10 per accepted ballot at transfer to the investigation |
| Research & Investigation | Ministerial deliberation | M$ 1,000 per model reservation outside Parliament and the Office of Institutional Deterioration |
| Research & Investigation | Parliamentary proceedings | M$ 1,000 per reserved intervention |
| Research & Investigation | Institutional deterioration | M$ 1,000 per reserved draft or comparison |
| Research & Investigation | Documentary research | M$ 2,500 per search reservation |

The three model services share one allowance. Each reservation appears on exactly one service line. The research ceiling reflects the daily model allowance and the maximum included search allocation after reserves. Actual availability depends on current quotas. The other divisions record services as incurred. Direct selection bypasses both electoral charges. An open poll with no votes incurs only the opening charge.

The register breaks down each decree’s recorded commitments by preliminary assessment, public consultation, investigation, parliamentary proceedings and publication. Operators can inspect an individual journal using the case identifier printed by `investigate`, or the consultation identifier as in this example.

```sh
swift run UselessAffairs treasury consultation-20814
```

Accounting starts with the Treasury migration. A reservation remains committed if the request fails or the response is lost. Reusing evidence, reading a statement and resuming a completed case incur no further commitment. The [accounting policy](docs/ARCHITECTURE.md#treasury) explains the relationship between quotas, cases and posting dates.

## Submit a question

After migrating the database, run the assessment alone, then resume with the same input.

```sh
swift run UselessAffairs investigate --question "Which sock color is most common?" --observations '["blue","green","blue"]' --one-step
swift run UselessAffairs investigate --question "Which sock color is most common?" --observations '["blue","green","blue"]'
```

The Ministry admits harmless curiosities with little practical value, declines consequential requests or asks for clarification. Admission and feasibility are separate. Try `--question "Should pigeons have a national anthem?"` without observations. A case can close without a finding if evidence or a suitable tool is missing. Enable Tavily explicitly to let the agent seek public evidence.

Offline assessment uses limited English and French keyword rules. On a configured Sprite, pass the same question options to `Scripts/investigate-openrouter "$MUA_MODEL"` for model-based assessment and planning. Both modes can tally categories or inspect and compare hyphen counts. Without web access, a free question allows up to five steps including assessment and at most three local tool calls.

Use non-sensitive inputs only. Arguments can appear in shell history and process listings. SQLite retains the inputs. The connected planner receives the question and aggregate facts. Raw observations stay local. Questions accept up to 480 UTF-8 bytes and observations accept a JSON array of up to 500 strings of up to 128 bytes each. Changing the question or ordered observations opens a separate case.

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

The case budget applies across runs. After an abrupt exit, an active lease may delay recovery for up to 60 seconds. Rerun the command after expiry. Only committed steps are guaranteed to survive. The command does not publish a decree, and HTTP requests cannot start investigations.

### Select a different investigation

```sh
swift run UselessAffairs investigate --sample umbrellas
```

The lost property case asks which weekday accounts for the most surrendered umbrellas. It uses a general frequency tally over synthetic categorical observations. The same tool can handle any question about the most frequent categories in a supplied dataset. The default municipality case uses a separate method. Both share the runner, budget enforcement, checkpoint storage and planner adapters.

New subjects can reuse existing methods when their evidence fits. A question requiring new computations or sources needs a corresponding implementation and tests.

### Review a disputed result

```sh
swift run UselessAffairs investigate --disputed --one-step
swift run UselessAffairs investigate --disputed
```

This separate synthetic case challenges the use of ASCII hyphens alone. The planner may inspect the names, establish a baseline, test an alternative counting rule, confirm the result or withhold the title. The available choices change with the evidence and remaining budget.

The offline planner first checks for typographic hyphens when capacity permits. If none are found, it skips the second calculation. In this fixture, counting U+2010 and U+2011 alongside ASCII hyphens changes the leaders. The agent retains both rankings and withholds the title. The ordinary sample still finishes in two steps.

### Execution limits

Limits are ceilings. The agent should finish as soon as the evidence is sufficient. The defaults in `InvestigationLimits` allow 15 minutes per invocation and 5 minutes per planner call, capped by the remaining execution time. Each sample allows up to four committed steps, including at most three local tool calls. Its model allowance is zero tokens and zero dollars.

A heartbeat extends the lease every 20 seconds during a long step. A timeout stops new work and leaves the last committed checkpoint available. An exhausted case budget carries over to the next invocation. See [lease and budget enforcement](docs/ARCHITECTURE.md#lease-and-budget-enforcement).

## Optional OpenRouter planner on Sprites 2

The [Fly connector](https://docs.fly.io/sprites/sprites-2/connectors) must already be connected and scoped to this Sprite and the OpenRouter chat completions endpoint. Keep credentials in the connector. Choose an explicit [tool-capable model](https://openrouter.ai/models?supported_parameters=tools) with an ID ending in `:free`. No default model or paid fallback is configured.

For a [Custom API connector](https://docs.fly.io/sprites/api/2026-12-01/connectors/create-a-custom-api-connector), use the name `openrouter`, base URL `https://openrouter.ai`, header authentication and the `Bearer` prefix. Restrict the connector to the intended Sprite and set `allowed_endpoints` to exactly `["/api/v1/chat/completions"]`. The adapter checks the origin, authentication metadata and path policy before sending requests. Enter the API key only in Fly's connector settings.

Optionally set `MUA_FALLBACK_MODELS` to one or two distinct, comma-separated free model IDs. All three connected commands validate the list before making a request. Keep the primary ID unchanged to resume a manual case. For example, on a staged Sprite:

```sh
export MUA_MODEL=nvidia/nemotron-3.5-super-vl:free
export MUA_FALLBACK_MODELS=nvidia/nemotron-3.5-lightning:free
VAPOR_ENV=production Scripts/investigate-openrouter "$MUA_MODEL" --tavily --question "Which cloud deserves an honorary hat?"
```

Free model availability varies. Every attempted model consumes a separate local reservation. Leave the fallback list unset to stop on the first failure.

From the package root **inside the Sprite**, with migrations applied, set `MUA_MODEL` to the chosen model ID. For a SwiftPM release build, run:

```sh
export MUA_EXECUTABLE=./.build/release/UselessAffairs
Scripts/investigate-openrouter "${MUA_MODEL:?Set a tool-capable owner/model:free ID}" --one-step
Scripts/investigate-openrouter "$MUA_MODEL"
```

The script defaults to `./UselessAffairs` for a staged binary. It runs `sprite-env connectors find openrouter` on each invocation and passes the discovery JSON to the CLI via a process-local environment variable. Never log or commit discovery output. The command exits on discovery failure, a rejected route, exhausted allowance or an invalid response. It does not retry with another model.

Append `--disputed` for the review or `--sample umbrellas` for the frequency example. Each model and sample pair has its own persistent case, distinct from the offline case. Reuse the same model to resume. The planner receives the question and a summary of any computed evidence. The counting tool runs locally. No decree is published. See [connector and cost controls](docs/ARCHITECTURE.md#connector-and-cost-controls) for limits and failure handling.

## Optional public research with Tavily

On a Sprite with both OpenRouter and the [Tavily Community API key connector](https://fly.io/sprites/ecosystem/) authorized, enable search for a single question. Use only public topics. Confirm the account has sufficient included credits and billing settings are appropriate before running.

```sh
Scripts/investigate-openrouter "$MUA_MODEL" --tavily --question "Do clouds wear hats?" --one-step
Scripts/investigate-openrouter "$MUA_MODEL" --tavily --question "Do clouds wear hats?"
```

The first invocation assesses the question. The second resumes that case. The planner can choose local analysis, seek evidence online, decline or request clarification. In a web investigation it can refine the search, cite a provisional finding or withhold judgment. The web option creates a distinct case from a local-only submission. Repeat the same options to resume.

Run migrations before enabling research on an existing database. Each case can use up to 25 Tavily credits across restarts and month boundaries. Each basic search costs one credit. A shared daily allowance can reduce that number. The agent should stop as soon as evidence is sufficient.

Allow both `GET /usage` and `POST /search` on the Tavily gateway. SQLite tracks reservations across workers sharing one database. The application sets aside 10% of the included monthly allowance, capped at 1,000 credits before the reserve. It never budgets for pay-as-you-go. Other applications using the account can still spend independently. Disable paid overages at the provider to prevent charges. The launcher discovers both gateways on every invocation. Do not provide API keys to the process.

Tavily receives model-generated queries. OpenRouter receives source hosts and short excerpts. Whenever a search is offered, the planner also sees all previous queries. The private journal retains the query, retrieval date, source URL and excerpt. Review the sources before relying on a finding. The application checks citation IDs but cannot establish that a source supports the model's interpretation.

## Run the daily cycle

A single scheduled command handles selection, opening the ballot, investigating the winner and publishing the decree. The individual commands below remain available for manual use. No public request starts the cycle.

Back up SQLite and run production migrations before the first run. Install the executable, templates, assets and executable scripts together. Configure both connectors and use a free tool-calling model. To advance the cycle once inside the Sprite, run the following from the application directory. This live run can open a public ballot, use credits and publish a decree.

```sh
VAPOR_ENV=production Scripts/daily-cycle "$MUA_MODEL"
```

The first wake prepares the ballot for the next 09:00 in Europe/Paris. The closing date identifies the edition. A delayed opening shortens the voting window without moving the deadline. The clock follows Paris daylight saving time. Quotas still reset at midnight UTC. Voting opens only after the previous ballot closes. Each invocation processes at most one due case, including on days with no new candidates. An overdue winner has priority over new selection expenses. An already prepared ballot can open immediately. Missed publication jobs remain queued. Missed editions are skipped. Repeated wakes preserve the deadline, votes, research checkpoints and published decrees.

### Quarter-hour sittings

With voting enabled, set `PUBLIC_CONSULTATION_SCHEDULE=sessions` on both the worker and the HTTP service. On a Sprite, the two processes can instead share a single `runtime/consultation-schedule` file containing the word `sessions`. Each process reads this file at startup. An explicit environment variable takes precedence. Pause scheduled wakes and restart the HTTP service when changing schedules.

Run `Scripts/daily-cycle` on the same five-minute wake. Each sitting begins on a UTC quarter hour. An ordinary ballot closes when its sitting begins. An earlier ballot always retains its original deadline. The worker skips missed voting windows and preserves unfinished investigations. It requires at least one minute of voting time.

Visit `/sittings` to see the order of business. The masthead shows the current procedure and counts down to the next sitting using server time. The board distinguishes booked matters from provisional slots. An open vote never identifies a winner.

A sitting opens the file at minute zero. At minute five, the worker can take one research step or hear an order. At minute ten, it can complete the investigation or resume interrupted work. A validated outcome stays sealed until the first wake at or after minute fifteen. The worker never waits in memory or calls a model just to fill the interval. Late work skips elapsed milestones.

The hour opens with an ordinary case. The next two sittings share a first-in, first-out queue for appeals and clarifications. The final sitting is reserved for a ministerial initiative. An empty seat goes to an ordinary ballot. Each complete decree accepts one collective appeal and one request for clarification. The appointment and any subsequent order appear on the decree page.

After the core command, the launcher invokes the [parliamentary worker](docs/PARLIAMENT.md) before optional Buffer dispatch. Ordinary investigations qualify in all four quarters, including vacant seats filled by a ballot. Called hearings remain separate. Each debate uses at most five free model calls against the shared allowance. A visitor can follow the written record or watch the 3D replay without spending credits.

The Court of Administrative Appeals can affirm, vary or reverse the original ruling. The Office of Further Clarification illustrates the original wording without amending it. Both procedures preserve the original decree. Citizens submit no text or personal details. A filing books a hearing without calling a provider. At the hearing, the worker uses the published record alone and charges the original case for each reserved deliberation. [Citizen proceedings](docs/ARCHITECTURE.md#citizen-proceedings) describes retries and quota limits.

At :45 the Office of Ministerial Consistency can [review its own record](docs/ARCHITECTURE.md#ex-officio-review). It checks decrees, appeal rulings and clarifications for incompatible instructions or unintended consequences. A corrective order appears alongside the original text with links to its supporting passages. If no action is warranted, no public entry is added. A new citizen order can bring the file back for review.

Use a separate database for a trial and leave Buffer disconnected. Back up the database before switching schedules. Session identifiers sort after historical daily identifiers. To reverse a trial, restore the matching pre-trial database and configuration together.

### Schedule on a Sprite

Use one [Fly Automation](https://docs.fly.io/sprites/sprites-2/automations) for the entire cycle. Set the target organization, Sprite and free model in the operator shell. If an automation already runs `Scripts/daily-cycle`, deploying the launcher updates its behaviour. Keep that single automation. The example below creates or replaces the named automation. Check the target and existing name before running.

```sh
MUA_APP_DIR=/home/sprite/mua/current
flyctl sprites automations create -o "$FLY_ORG" "$MUA_SPRITE" daily-cycle \
  --cron '*/5 * * * *' --timezone UTC --exec --after sleep_if_woken --timeout 35m -- \
  /usr/bin/env VAPOR_ENV=production "MUA_FALLBACK_MODELS=${MUA_FALLBACK_MODELS:-}" \
  "$MUA_APP_DIR/Scripts/daily-cycle" "$MUA_MODEL"
```

This example checks every five minutes. The vote closes at the stored deadline even if the Sprite wakes later. The automation timeout covers the entire launcher, including the optional workers. Idle checks use no model or search credits, although Sprite wakeups can consume compute time. To change the voting window, pass the consultation settings below as additional arguments to `/usr/bin/env` before the script path. Changes apply to future ballots.

### Office of Public Communications

The Office selects one decree for the **Official Gazette** on LinkedIn. It may decline to issue an edition. Each post reproduces the public question and the ruling, with a permanent link when configured. Ballots, appeals, clarifications and financial statements do not generate posts.

The first eligible wake from 08:00 to 16:00 UTC can prepare the daily edition. Set `MUA_GAZETTE_DAILY_LIMIT=2` to allow a second, distinct selection from 16:00 to midnight UTC. The default is `1`. Missed windows expire. Each edition uses at most one free OpenRouter call and no searches. The worker considers up to 12 recent rulings from the previous 24 hours.

1. Apply the migrations. `CreateGazetteEditions` expires pending notices from the old per-event schedule. Existing Buffer posts, drafts and delivery receipts remain untouched. Only new rulings recorded with a configured channel enter selection.
2. Configure a Fly Custom API connector for `https://api.buffer.com` using Bearer authentication, restricted to the intended Sprite. Keep the Buffer credential in Fly. The worker needs permission to read the selected channel and create posts. Buffer’s write permission also allows publishing, so restrict access to the connector.
3. Set `MUA_BUFFER_CHANNEL_ID` in the **automation** environment to the Buffer channel ID of the intended LinkedIn Page. Use the Buffer ID, not the LinkedIn company number. Leaving it unset disables selection and delivery. The worker never selects a channel by name or list position.
4. Optionally pass `PUBLIC_SITE_ORIGIN` to the same automation for permanent links. Settings on the HTTP service are separate. Omit the origin while the site is private.

Set `MUA_BUFFER_MODE` on the automation. Changes apply on the next invocation without rebuilding. An invocation already running keeps its original settings.

| Mode | Delivery |
| --- | --- |
| Unset or `draft` | Save an unscheduled draft for manual review. |
| `publish` | Request [immediate publication](https://developers.buffer.com/guides/rest-migration.html) of new notices. Enable only after making the site public and configuring the same `PUBLIC_SITE_ORIGIN` on the HTTP service and automation. |
| Other values | Halt the communications worker. The daily cycle remains independent. |

An event created with a channel can only go to that page, even as a draft. A channel mismatch defers delivery. Earlier draft-only notices remain draft-only. The worker checks the linked record without credentials before submission. If the page is private, redirects or lacks the matching canonical URL, the worker defers the notice until a later check or expiry. Switching back to `draft` cannot recall a submission already accepted by Buffer.

`Scripts/daily-cycle` runs `dispatch-communications --openrouter "$MUA_MODEL"` after the main command. To prepare a [Buffer draft](https://developers.buffer.com/examples/create-draft-post.html) manually inside the Sprite, use the same free model and automation settings. This counts toward the same edition limit, even when automatic delivery is set to publish. Omit `--openrouter` to retry an existing selection only.

```sh
export MUA_BUFFER_CHANNEL_ID="${MUA_BUFFER_CHANNEL_ID:?Set the Buffer channel ID first}"
MUA_BUFFER_DISCOVERY=$(sprite-env connectors find api.buffer.com)
MUA_SPRITE_DISCOVERY=$(sprite-env connectors find openrouter)
export MUA_BUFFER_DISCOVERY MUA_SPRITE_DISCOVERY
VAPOR_ENV=production ./UselessAffairs draft-communications --openrouter "$MUA_MODEL"
```

Check the private `public_communications` ledger if the process stops during delivery. A `submitted` event was accepted for publication by Buffer. Check final delivery in Buffer. An unconfirmed `reserved` event may already have a draft or public post in Buffer. Compare the consultation or decree reference in Buffer before taking any manual action. The worker will not resend it.

## Prepare a ballot manually

Run migrations first. On an authorized Sprite, this command needs only a free tool-calling OpenRouter model. Selection makes no Tavily requests.

```sh
Scripts/select-topic "$MUA_MODEL"
```

Append `--one-step` to commit one editorial checkpoint. Repeat the command within the same voting window to resume. After a crash, allow 150 seconds for an outstanding request reservation to expire. A finished edition returns the same ordered shortlist without new provider calls. The first topic is the ministry's recommendation. The Office of Rejected Affairs Appeals fills vacancies from the National Reserve of Unresolved Affairs, then reconsiders today's eligible submissions.

The Founding Commission submits twelve authored motions. The first new edition considers up to eight of them without a generation call when the batch is full. It aims for three founding seats, then two, one and none. Each opened ballot with three ordinary nominations advances the handover. Founding motions are identified on the ballot and receive the same editorial, safety and duplicate checks as generated proposals. Authorship confers no advantage in a tied vote.

After the founding handover, the Ministry first consults a working stock of up to 20 questions that have never appeared on a ballot. Three admissible questions can open a vote without a model call. With one or two ready, the Ministry keeps their places and commissions a fresh batch. A candidacy leaves the stock when its poll opens and otherwise expires after the third UTC date following its original edition.

A fresh batch normally takes two model calls. The generator suggests eight questions without seeing earlier topics. It draws inspiration from everyday life and three randomly selected fields, leaving three questions entirely open. A shorter batch can proceed once it brings the total to three valid candidates. A separate reader checks for repeats against past ballots, ranks the wording citizens will see, briefly explains each choice and flags weak, unsuitable, unsafe or repeated questions. Only safe alternates can appeal. See [daily topic selection](docs/ARCHITECTURE.md#daily-topic-selection).

Opening a ballot discards rejected proposals and their private assessments. The daily worker also prunes expired stock and superseded selections. Back up SQLite before upgrading and run migrations before restarting the worker. See [editorial retention](docs/ARCHITECTURE.md#editorial-retention).

The reserve ranks up to 20 matters from the preceding 30 edition dates. A matter becomes eligible for a second and final candidacy three days after its original ballot date. A winning matter may return only after a public ministerial abstention and an approved reformulation. The [admission rules](docs/ARCHITECTURE.md#appeals-and-the-national-reserve) preserve the research budget and separate permission to stand from evidence for a decree.

This command prepares a private slate. Its questions enter ballot history only when the daily cycle or the manual consultation command opens the consultation. Missing the opening window leaves the questions eligible for a later ballot.

## Open a consultation

After migrations and a completed selection, run the following from the package root.

```sh
swift run UselessAffairs consult
```

The command uses the current edition by default. Pass `--day 21000` to use the day number from a specific MUA reference. Repeating the command returns the original deadline or the winning reference. A new ballot cannot overlap the previous one. Open the next edition once the previous deadline has passed.

| Setting | Default | Effect at opening |
| --- | --- | --- |
| `PUBLIC_CONSULTATION_ENABLED` | `true` | Set to `false` to select the ministry's first choice immediately. |
| `PUBLIC_CONSULTATION_SCHEDULE` | `paris` | Close at 09:00 Paris time. Use `sessions` for fixed UTC quarter hours or `duration` for a relative voting window. A regular duration other than 86400 selects duration mode unless explicitly overridden. |
| `PUBLIC_CONSULTATION_DURATION_SECONDS` | `86400` | Voting period from actual opening in duration mode, in seconds (1–604800). |
| `PUBLIC_CONSULTATION_FIRST_DURATION_SECONDS` | Same as the regular duration | Override the first consultation in duration mode, for example with `60` for a demo. |

Visit `/consultations` for the latest ballot or `/consultations/<day>` for a specific one. Every new public vote requires three distinct matters. If the desk cannot fill all three places safely, the daily cycle reports the shortfall and skips that vote. Only explicitly disabling voting allows direct selection. Existing ballots keep their original choices and deadlines. The highest vote count wins. The prior ranking resolves ties among leaders and determines the result if nobody votes.

The server accepts one vote per signed browser credential. Clearing cookies or switching browsers can permit additional votes. Live totals remain hidden. The first scheduled check after the deadline removes participation markers from the live database. Opening a new ballot also clears the previous markers. At the deadline the same URL displays the integrity report, including rejected submissions and sensitivity to bursts of activity. No model or search is invoked by a public request. Run Vapor in production mode behind HTTPS for secure cookies.

## Office of Institutional Deterioration

While a ballot is open, the Office can use an idle wake or the interval between signing a decision and publishing it. If time runs short, the blind comparison can resume at a later sitting on the same UTC day.

The Office uses the reader’s comment to revise one promising unseen alternate, falling back to the National Reserve if none is available. A second reader sees the two anonymous versions in alternating order. Only a clear improvement on the same premise can qualify an unseen alternate or replace a question in reserve. A tie confers no new eligibility.

Run migrations before upgrading. The Office uses up to two free model calls per UTC day and no searches. Its commitments appear under `refinement-<UTC day>` in the Treasury. The monthly statement lists these reservations under **Institutional deterioration**, including attempts that leave the original wording intact. The original ballot, votes, recall date and two-candidacy limit remain intact.

## Investigate closed ballots

Opening a ballot also schedules its winner in SQLite. The deadline freezes the result even when the site has no visitors. The first worker run at or after that deadline starts the investigation. Each run handles one due ballot. It resumes interrupted work and publishes the final decree in the [register](http://127.0.0.1:8080/decrees) under reference `MUA-DEC-<day>`.

The winning question starts its research after voting closes. The Clerk prepares opposing briefs. In a separate call the Minister weighs them as anonymous positions A and B, presented in random order. Swift maps the choice back to the public record. Earlier cases keep their original arguments and verified research. The Ministry may issue a discretionary ruling on the arguments alone, with an explicit notice when no source is cited. The decree presents the motion, the opposition’s argument and the ministerial decision. The Ministry may openly side with either argument or issue its own alternative ruling.

The decree records the question, UTC publication time, decision, statement of reasons and a link to the electoral report. A ruling lists the sources cited by the agent. As a last resort, the Ministry may publish a reasoned abstention with a fresh citation. This requires closed research and a gap of at least 30 edition days between abstentions. Links point to external sites. The register omits search queries, snippets and internal case records. Manual `investigate` runs remain private.

Run the new database migration before upgrading the worker and HTTP service. Existing title-only entries remain readable. Previously closed cases already removed from the queue are not republished.

For a controlled run on the Sprite, use `VAPOR_ENV=production Scripts/investigate-due "$MUA_MODEL" --one-step`. The next attempt becomes eligible five minutes after the previous claim. A live investigation lease prevents overlapping runs.

## Continuous deployment

A push to `main` runs the Linux tests and builds a release from the locked dependencies. GitHub Actions tests migrations on an empty database and sends only the executable, assets, templates and launchers to the existing Sprite. A manual run on the current `main` commit can repeat a failed deployment.

Configure the GitHub environment `ministry-production` for the `main` branch only. Its `SPRITE_TOKEN` secret needs `read,exec,services` on the target Sprite. Rotate it before expiry. The build job has no deployment credentials.

The active application lives at `/home/sprite/mua/current`. Use this path for `MUA_APP_DIR` after the first deployment. The original `/home/sprite/ministry/runtime` directory remains the single durable data directory. The deployment takes a SQLite backup before migrating, checks the homepage, register and consultations over loopback and retains the previous application and five backups under `/home/sprite/mua`. Keep schema changes compatible with the previous executable. Recovery switches back to the previous application without restoring the database over newer writes. Backups on the same disk do not protect against loss of the Sprite.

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
