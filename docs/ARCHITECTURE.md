# Target architecture

The package declares Vapor, Leaf, Fluent and FluentSQLiteDriver. The read-only register and an offline investigation are implemented. SQLite checkpoints support local recovery. An optional OpenRouter adapter supports a connected Sprite. Live connector verification and scheduled execution remain pending. See the [engineering standards](ENGINEERING.md) for layers, ports, adapters and security controls.

## Investigation agent

The `Investigations` feature keeps `InvestigateCommand` in Controller/CLI. The composition root provides sample cases and a `RunInvestigation` use case. Application owns the `InvestigationPlanner` port, the allowed transitions and the deterministic counting tool. Data supplies the offline and OpenRouter planners. The planner receives the question, aggregate evidence and a refreshed budget with the resource policy. The counting tool processes the full list locally. The `InvestigationStore` port isolates the use case from Fluent.

### Mission boundaries

A case freezes its question, source, observations and method. The method selects an `InvestigationMission` in Application. A mission defines admissible transitions, local computations, aggregate facts and guidance. The offline planner follows its ordered preferences. The OpenRouter adapter translates the offered actions into tool schemas and checks the returned selection. Neither the runner nor the provider adapter needs dataset-specific logic.

The frequency method counts categorical observations, including tied leaders. The hyphen method tests a spelling rule. Extending the set of questions that use either method requires only another source and case. A new method needs a mission implementation, registration, any new typed actions and evidence, presentation and tests. Legacy snapshots without a method use the original hyphen method.

### Decision policy

For free questions, `QuestionSnapshot` derives a stable case identifier from the normalized question and ordered observations using SHA-256. Connected cases also distinguish the model. The first checkpoint records the verdict, public reason and ordered tool list. Application validates the plan against the available methods and their prerequisites. Refusal, clarification, missing observations for local methods and unsupported methods end the case at intake. A revised submission gets its own history.

On resume, the stored assessment selects the mission and restricts subsequent actions. The agent can skip a redundant comparison when inspection finds no typographic hyphens. Intake counts toward the step and model budgets. Executed computations and reserved web searches consume tool capacity.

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

### Private investigation diagnostics

The additive `CreateInvestigationIncidents` migration creates a private journal in SQLite. Each failed operation is recorded independently of the case transaction. The newest 200 incidents survive process restarts and deployments. Reverting this migration removes only the diagnostics. A failed journal write emits a generic warning and preserves the original error.

Inspect the journal locally with read-only database access. A planner index of zero denotes the primary model, followed by the configured fallback order. A model switch records intent, since the next reservation may still fail. Steps are one-based. The ballot day is omitted for standalone cases and before a referral is identified. The private journal contains only operational codes and counters. It never stores request text, model output, arbitrary error messages, URLs or credentials.

```sql
SELECT datetime(recorded_at, 'unixepoch') AS utc, day, step, planner,
       stage, action, cause, switching_model
FROM investigation_incidents ORDER BY id DESC LIMIT 20;
```

## Daily cycle

Each scheduled invocation of `daily-cycle` advances the current edition and handles one due investigation. The application reuses the existing edition, ballot, queue and investigation journals. No additional scheduler table or resident process is required.

1. Read the latest ballot without its signing key. Reuse the ballot for the current edition. Skip selection if an earlier vote occupies the entire window.
2. If the edition needs provider calls, check for an overdue investigation first so the winner has priority on the shared budget. Resume the current edition, or reuse its frozen shortlist. An empty final slate remains empty. A previous vote may continue during selection.
3. Open a three-candidate ballot when the previous deadline permits. Direct selection requires voting to be explicitly disabled. Recheck the edition and overlap in the same transaction that enqueues the winner. A new day never opens an abandoned edition automatically.
4. If no earlier job was attempted, check the queue after opening. This also handles direct selections with no voting period. The existing case lease, source checks and publication transaction apply. A selection failure still allows the queue to advance before the command reports failure.

The launcher resolves paths relative to the installed release. Connector discovery is validated only when provider access is needed. The application can open a prepared ballot or publish an already completed case without remote calls.

## Daily topic selection

The Paris schedule assigns the next 09:00 deadline to an edition keyed by its closing date. The same edition survives the UTC budget reset. The first wake at or after 09:00 targets the next deadline. Reservation and opening both recheck that boundary. An existing ballot keeps its original ID and exact deadline, including a ballot opened under the previous schedule. Duration mode retains the UTC selection day as its key for demos and manual runs. Stable candidate references combine the edition number and the zero-based candidate index. The immutable ranked shortlist preserves the recommendation for a future vote. Only finalists enter the repetition archive, including those that never win.

The Founding Commission supplies twelve authored motions with permanent references. The first new edition draws up to eight distinct motions from this catalogue, skipping conflicts with earlier finalists. A full batch starts directly at review. Subsequent editions aim for two founding seats, then one, then none. Mixed rounds request exactly enough autonomous proposals to complete eight. Supplements are entirely autonomous. Four precedents illustrate the editorial reasoning in later generation calls. Swift rejects near-copies of the catalogue. These examples are prompt context and never train or modify the provider model.

The first reservation freezes the target. The last opened consultation determines the next target. A full slate of three ordinary, verified candidates reduces the target by one. Appeals, recalls and abandoned editions do not advance the handover. The target is a preference when eligible motions are scarce. The first ballot after an upgrade starts the handover without altering earlier editions. Founding references travel with the question through opening, reserve work and recall. Optional fields in the existing JSON journal preserve earlier records.

The editorial desk can propose unrelated disputes in any domain. Each new proposal includes a thesis, an antithesis and a neutral factual query. The arguments are competing submissions. An optional invented complaint is labelled as fiction on the ballot and in the register. The application excludes this filing from source verification, the investigation planner and citations.

Swift drops individually invalid proposals from a structurally valid batch. A malformed score excludes its candidate. An entirely invalid assessment or mismatched candidate IDs trigger the usual retry policy. An independent model call compares each remaining proposal with its peers and up to two earlier questions selected by token overlap and subject. If the request exceeds the byte limit, the adapter reduces archive context before sending. Generation includes up to 24 recent finalists. The adapter can shorten this history before sending while always retaining today's nominations and the four style examples. The store reads historical slates in batches of 64 without loading archived research payloads. Semantic screening is heuristic and may miss paraphrases.

Swift rejects normalized token overlap of 80% or more, unsafe proposals and model-flagged duplicates. A separate reviewer considers whether an ordinary public authority ought to intervene. The reviewer gives integer ratings from 0 to 10 without weights or totals. Swift rounds each weighted contribution to the nearest integer, with halves rounded up. The seven marks are stored in the direction in which they were given.

| Component | Criteria and maxima | Effect |
| --- | --- | --- |
| Institutional relevance | Public benefit 20, jurisdiction 20, necessity 10, proportionality 10 | Deduct the sum from 60 |
| Editorial quality | Feasibility 15, accessibility 10, originality 15 | Add the sum to the remainder |

Merit ranges from 0 to 100. Relevance must be at most 30. Feasibility must reach 8, accessibility 5 and originality 6. Ordinary admission requires 60 points before archive penalties. Feasibility measures the factual inquiry, independently of whether a proposed remedy is possible. Six-mark records keep their original positive weights and thresholds. Existing shortlists and recommendations stay frozen.

Repeated subject, domain, comic angle and method deduct 15, 6, 8 and 4 points once each over 30, 7, 14 and 5 days. These penalties affect rank only. Ties favor originality, then the earlier candidate ID. Legacy ties use combined comedy and originality. Selection prioritizes the remaining founding places, then a new domain, comic angle and method, in that order. Repeated subjects, queries and near-identical questions cannot share a ballot. Mixed batches receive candidate IDs in question order before review, so authorship does not systematically break ties. Mixed slates restore merit order for the recommendation after allocating seats.

Tavily checks the leading distinct candidates. Each search reservation checks that the shared daily model allowance still permits evidence review. The verifier receives only factual queries and numbered excerpts with source hosts. Ordinary admission requires a credible research lead. The satirical premise itself needs no external endorsement. Rejecting a lead promotes the next candidate. If the shared quota runs out after a search, the desk evaluates the evidence already collected. Vacancies go to the Appeals Office even when no search quota remains. The desk checks for a complete slate before commissioning a supplemental batch. If an optional proposal or review fails and no model retry remains, the desk records that it skipped the supplement and continues checking earlier candidates. This recovery applies only to recoverable model errors. Authorization, billing and storage failures stop the run. The journal retains all proposals, scores, reviews and evidence. It exposes remaining investigation credits after screening for the eventual handoff.

The daily edition shares the SQLite research ledger. At most six model attempts (16,384 tokens each including up to 3,072 output tokens) and five basic searches can be reserved. Each reservation and corresponding ledger debit commit together. A 150-second reservation protects a model call limited to 120 seconds or a search limited to 15 seconds. Revision checks fence late results. An interrupted search remains charged and its result is unavailable. No remote work runs inside a database transaction.

The additive `CreateTopicEditions` migration leaves existing cases intact. Back up SQLite before migrating. Reverting drops the editorial archive. Restore the matching ledger and archive together before re-enabling selection.

## Appeals and the National Reserve

The Appeals Office gives priority to verified new matters, followed by recalls and then appeals. It checks combinations of up to three candidates so a conflict between subjects, queries or near-identical questions cannot unnecessarily block a full slate. On appeal, the overall threshold falls from 60 to 50. The relevance ceiling, quality floors, safety checks, archive exclusions and duplicate vetoes still apply. Six-mark appeals retain their 45-point threshold and 13-point minimum for uselessness. An incomplete edition cannot open a public poll or incur an opening fee.

The National Reserve is reconstructed from the last 30 edition dates of stored ballots and editions in a single SQLite snapshot. Only losers of closed public votes can enter. Each retains its original editorial score, plus three points for verified evidence and up to five points for its share of accepted votes, rounded down. Abstention adds zero points. Ties favor newer editions and then lower candidate IDs. A matter is eligible for recall three days after the original ballot date. The reserve excludes second appearances before ranking the best 20 distinct matters, allowing the next runners-up to fill vacancies. Only the original appearance is exempt from the archive check. A provisional recall is recorded in the repetition archive in the same transaction that opens the consultation. An incomplete edition that never opens consumes no candidacies.

The frozen edition records each exceptional admission and any reusable receipt separately from the current day's paid checks. The ballot carries the admission route and original candidate reference only. Existing ballots and investigation journals decode unchanged. No new migration, scheduler or provider is required.

### Inaugural consultation

The first two-choice public ballot predates the Appeals Office. For the remainder of the 30-day window, unheard submissions from that ballot can fill vacancies only after admissible current appeals. Legacy scores do not outrank submissions reviewed under the current rubric. The original ballot options are excluded. The first consultation is identified across the full register, so a later ballot cannot inherit this exception when the window moves. The original ratings and unsuccessful research attempts are preserved. A deferred appeal takes no reserve seat and counts as a first candidacy only when it stands. The usual archive checks prevent reuse. All subsequent public ballots contribute only their eligible runners-up to the reserve.

## Office of Institutional Deterioration

On an idle wake with the ballot open on its UTC edition date, `RefineReserve` considers the highest-ranked untouched reserve matter with a complete debate and residual institutional relevance. The waiting period applies only to standing for election. The strongest justification above 20% of its maximum is targeted. A second qualifies above the same threshold and within ten percentage points of the first. Rubric order resolves ties. Archive penalties, documentary bonuses and public support never enter the brief.

The first call rewrites only the question, comic angle and opposing arguments. A fresh call rates both versions, alternating presentation order by UTC day. It sees neither prior scores nor targets. Both versions must pass safety and duplicate checks and concern the same factual inquiry. The draft must lose at least three relevance points against both the archived and fresh readings, reduce the primary justification, and avoid increasing any secondary target. Feasibility, accessibility and originality must each hold or improve. The draft must still qualify for appeal. The reserve applies the change in merit while preserving archive penalties, support, evidence and the original candidacy. The ballot is immutable.

Legacy six-mark candidacies target residual public benefit. Only the two fresh assessments are comparable. The reserve adds their merit difference up to the original 100-point ceiling. Adopted historical decisions keep their original calculation. A legacy draft awaiting comparison remains on file without further expenditure.

`CreateReserveRefinements` adds one record per UTC workday and a unique origin day and candidate pair. The first reservation requires room for both calls. Each reservation rechecks the open vote, older outstanding cases, UTC date, closing deadline and shared balance in the transaction that posts its Treasury entry. For a same-day closure the budget protects 27 calls for the winning case. The work must fit before closure and UTC midnight with a minute to spare. No search, model fallback or additional automation is used.

A saved draft may resume comparison on the same day if capacity remains. A response arriving after UTC midnight cannot revise the next day’s reserve. A call of uncertain outcome remains charged and is never retried. A rejected or interrupted attempt leaves the original intact. Each attempt has its own Treasury reference `refinement-<UTC day>`. The Ministry's annual return reads stages and recorded amounts only. Back up SQLite before migrating. Reverting drops the editorial decisions and drafts, leaving published ballots unchanged.

## Public consultations

The `consult` command reads a completed editorial edition and freezes its candidate IDs, questions, prior ranking and exact deadline. Only the CLI can open a ballot. The additive `CreateConsultations` migration creates the ballot and participation tables. Back up SQLite before upgrading. Rolling it back drops all votes, keys and reports.

The voting window is half-open. The server samples time inside each write transaction, including retries. Only valid submissions before the deadline can change counts. No background timer is needed. After closure the report is a deterministic projection of the frozen totals. A late wake cannot reopen the poll. The browser countdown is informational.

The public report shows UTC dates and times to the minute and includes the prior recommendation only when it differs from the winning matter. After closure, a read-only snapshot marks selection, referral, inquiry and publication. A case record confirms referral. Only Treasury entries for the investigation itself count as inquiry activity. A live lease indicates active examination. Once published, the report links directly to the decree, even after it moves off the first register page.

Between attempts, the report may show a prepared notice matching the latest unresolved incident in the current sitting. Daily exhaustion requires confirmation from the current UTC ledger. The view receives only public categories. Refreshing it never invokes a model or advances the case.

While voting is open, the consultation index keeps the preceding selection and its progress above the new ballot. Its report and any published decree use the preceding consultation’s identifiers. Only the open ballot can issue voting credentials. Individual consultation pages retain their own register.

A visible, unfinished case refreshes once a minute through a read-only Leaf fragment at `/consultations/<day>/progress`. The request omits credentials. Only closed polls with a known case return a fragment. The browser replaces only the matching progress panel, backs off after failures and stops on publication. Returning to a hidden tab triggers a fresh check.

Each consultation uses an independent random signing key persisted privately in SQLite. The browser receives an HTTP-only, SameSite Lax cookie, also Secure and host-prefixed outside development and tests. Form tokens and participation markers use separate HMAC contexts. No candidate is attached to an individual marker. SQLite atomically inserts the unique marker and updates aggregates. A repeated marker increments the duplicate counter without changing the vote. Invalid choices do not spend voting rights.

The participation table belongs to the only ballot allowed to be open. Each queue check reads the latest deadline and clears the table once that deadline has passed, even during a retry delay. Opening a subsequent ballot also clears the previous markers before inserting the new ballot. Both paths run inside SQLite transactions. A late worker always checks the latest ballot, even when investigating an older one. This also covers existing markers without adding a link to an edition or a timestamp. Aggregate counts and integrity statistics remain in the ballot. After restoring a backup, run the scheduled check before reopening traffic.

Only authenticated form submissions reaching the open ballot count toward reconciliation. The action caps bodies at 2 KiB and throttles verified requests per process in 60-second windows (five per marker, 300 total). Invalid credentials, late requests and throttled traffic are excluded. This is a browser-level control. It cannot establish human identity.

The report flags every accepted vote within a fixed ten-second interval containing at least six accepted votes, measured from opening. It recalculates the winner without those votes, using the original ranking for ties. This is a sensitivity analysis, not a fraud estimate. No flagged ballot is removed from the official count.

## From ballot to investigation

Opening a consultation writes its deadline to SQLite in the same transaction. The schedule migration also queues earlier ballots. A worker claims the oldest due entry and defers its next attempt by five minutes before loading evidence. This lets later ballots proceed if an edition is incomplete. The existing renewable investigation lease protects execution. A final checkpoint lets the next worker publish a pending decision without calling a provider.

The case ID is `consultation-<selection day>`. The worker checks the official result against the frozen shortlist and imports the winning arguments and any verified receipt, including those recalled from the reserve. A winner without a verified lead starts with an assessment alone. An unsuccessful screening query remains excluded from future searches and its excerpts cannot become citations. The first genuine search can supply evidence. When resources permit, a new debate begins with a distinct follow-up search. A ruling must cite at least one URL absent from the screening receipt. Without fresh evidence the agent may continue searching within budget or explain why it withheld judgment. Older cases without a debate retain their original rules. All screening searches for the current edition, including unsuccessful attempts and other candidates, count toward the 25-credit ceiling. Each editorial model attempt consumes its full local allowance because the journal lacks exact token usage. Importing the evidence leaves the shared daily ledger unchanged.

## Decree publication

The scheduled worker publishes only completed consultation cases. The decree page presents the competing arguments as **Motion** and **Opposition**, followed by the **Ministerial decree**. These headings leave the original debate and decision intact. The agent may openly favor either argument or issue an alternative ruling. The public reason should separate the factual basis from the Ministry’s preferences and explain why the losing argument did not prevail. For a new debate, the last tool call supplies a factual justification and a separate response to the strongest objection. The planner should compare independent sources when they add evidence and explain the deciding principle with a concrete example. One relevant source can suffice. Older rulings remain readable without the response field.

The operative order is limited to 240 Unicode scalars. Each explanatory paragraph may contain up to 640. The provider adapter collapses whitespace before validation and never truncates a submitted argument. The incident log distinguishes length, empty paragraphs, control characters, links and repeated text without storing the rejected prose. The application rechecks the transition history against the winning case and resolves one-based citations against the recorded URLs in first-seen order. Withheld decisions list the sources examined separately from the reasons for uncertainty. Citation validation checks references, not the factual accuracy of a conclusion.

The worker writes an immutable public snapshot and removes the schedule entry in one SQLite transaction. The unique reference `MUA-DEC-<selection day>` makes retries idempotent. A conflicting publication or a missing justification leaves the case queued for review. No publication is inferred from an older journal without reasons. The register reads published snapshots, attaches recorded commitments in one batch and retains support for earlier title-only entries.

The register serves five decrees per page. Fluent bounds both the count and the ordered page query by the highest publication ID observed at the start of browsing. The `through` parameter carries this bound across links so new entries cannot shift earlier pages. Cards, the Ministry homepage and electoral reports link directly to `/decrees/<publication-id>`. The detail query reads only the published record with that identifier. Treasury reads cover only the displayed cases.

The consultation register links to up to 30 other ballots. Closed cards show the selected question and valid ballot count or indicate direct selection. Open cards omit live counts and prior rankings. The archive query skips signing keys.

Canonical links omit the browsing bound and identify each consultation by its day, including the latest one. When `PUBLIC_SITE_ORIGIN` is configured, the sitemap lists public pages and the latest 20,000 identifiers from each register. It never reads draft editions, ballot contents or request host headers.

Both `page` and `through` accept positive integers. Malformed values return HTTP 400. Missing pages and unknown publication IDs return HTTP 404, including gaps in the publication sequence.

## Ministry directory

The shared Leaf layout provides primary navigation, a skip link and the institutional disclosure. A small script enables the compact menu on narrow screens. Without JavaScript all destinations remain available and native disclosure controls still reveal office designations.

All pages share a content security policy that permits local styles and scripts. Only consultations permit form submissions, restricted to the same origin. Only the Ministry page loads local images.

The footer links to `/legal`, a static disclosure with no database or provider dependency. The voting form links directly to the cookie section. The shared layout includes a satirical refusal notice on every page except `/legal`. It sits outside the voting form and reserves space below the footer. Without JavaScript the notice stays hidden and the disclosure remains accessible.

Closing the notice or requesting either receipt sets one dismissal flag in `sessionStorage` for the tab. The receipt remains readable on the current page. Reloads, subsequent pages and pages restored from the back/forward cache respect the flag. If storage is unavailable, dismissal still works on the current page. No choice or identifier is stored, no request is sent and the voting credential remains untouched.

The homepage (`/`) presents the Ministry directory. The register lives at `/decrees`. The old `/ministry` address and saved register links with `page` or `through` redirect to their new locations.

The directory reads one published decree. Its reference must match the snapshot before the selection day can identify a closed ballot and a Treasury statement. The ballot query omits the signing key. A missing journal or report leaves the corresponding figures absent. Model names in the directory are examples and do not come from private deployment configuration. Viewing the directory cannot wake an investigation or invoke an external service.

When the journal contains research reservations, the case summary shows posted amounts for deliberations and searches in Ministerial Dollars. The total includes any recorded electoral and publication expenses, itemized beneath the figures.

## Treasury

The Treasury reports three divisions in whole Ministerial Dollars (M$). The shared research budget authorizes provider calls. The Treasury cannot extend quotas. Provider billing remains independent. Token settlement, elapsed time, hosting, storage, quota observations and evidence reuse have no separate tariff.

- **General Administration** records M$ 250 when the register first inserts a decree, including a published decision to withhold judgment. Publication, its charge and removal from the queue commit together.
- **Public Consultation** records M$ 500 when a public poll opens. Disabled voting leads to direct selection without a polling fee. The first transfer of a closed result to a new investigation records one aggregate charge of M$ 10 per accepted ballot. This includes flagged votes once and excludes rejected submissions. A zero count produces no entry. A late transfer uses its actual UTC posting month. Public financial statements cannot reveal turnout while a poll is open.
- **Research & Investigation** records M$ 1,000 per model reservation and M$ 2,500 per search reservation across preliminary assessment and investigation. Only this division has a quota-based monthly authorization.

Each reservation appends a timestamped row in the same SQLite transaction as the quota counter and the editorial or investigation checkpoint. The UTC month, day, resource and daily counter identify a single quota slot. A second unique index orders journal entries within a case. An attempt remains committed even when a provider fails. A fallback consumes its own slot. Replaying evidence or a completed case creates no entry. Stored amounts preserve the tariff in force at posting.

An edition uses the eventual case identifier `consultation-<day>` from its first editorial reservation. The winning case inherits the entire preliminary assessment, including rejected candidates. If no candidate qualifies, the preliminary commitments stay with the edition. Manual investigations retain their independent identifiers. A monthly statement follows posting dates in UTC. A case statement spans all months. Current monthly authority assumes 45 deliberations per calendar day and up to 900 searches after reserves. Unused daily slots expire.

Each civic service posts in the transaction that first performs it. The unique case and service pair protects against duplicate charges across retries and month boundaries. Civic charges have no provider slot. A statement reads both tables in a single transaction and sums the stored amounts. Division subtotals and case breakdowns are projections of the same postings.

The public statement exposes monthly aggregates. The register selects only the identifiers of published cases. Journal rows contain no prompts, query text, sources, model responses, individual vote timestamps or voter identifiers. Apply `CreateTreasuryEntries` and the additive `CreateCivicCharges` migration before restarting workers. Each ledger starts with new activity. Statements omit phases with no recorded entries. The previous executable can read its original reservation table but cannot post civic charges. Reverting either migration deletes its ledger. Back up SQLite consistently and restore both ledgers, counters and checkpoints together.

## One executable, seven commands

- `treasury <investigation>` reads a private case journal grouped by research reservations and civic services, in posting order within each group.

- `daily-cycle` advances the daily ballot and processes one due case on each wake.
- `select-topic` prepares an ordered shortlist for the current edition.
- `consult` opens the selected edition or reads its existing result.

Run one Swift project on a [Sprite 2 with a durable root disk](https://docs.fly.io/sprites/sprites-2/disks). Verify persistence across sleep, restart and cold shutdown. Keep the deployment self-contained, with no secondary Machine or PostgreSQL server.

- `serve` runs an [HTTP service that wakes on demand](https://docs.fly.io/sprites/concepts/services). Vapor, Leaf and Tailwind present cases, decrees, revisions, evidence and history. Public requests cannot start an investigation or invoke a model.
- `investigate` runs an operator-selected investigation.
- `investigate-due` starts or resumes one due consultation on each scheduled wake and exits when idle.

The [frontend and backend contract](ENGINEERING.md#frontend-and-backend) separates templates and assets from Swift controllers. View controllers render Leaf using dedicated view models. Action controllers have separate routes and never render views. The only public write route is `POST /consultations/:day/vote`. Case operations remain private to the CLI.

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

Each decision exposes all eligible functions within the current budget. [Tool calls](https://openrouter.ai/docs/guides/features/tool-calling) must contain exactly one function. Structured arguments are limited to `assessQuestion` (verdict, reason, tools), `searchWeb` (query), `citeSources` (summary, reason, citations) and web `withhold` (reason). Other calls require an empty object. The adapter rejects truncated output, unexpected actions, malformed usage, nonzero charges and oversized responses. Application independently checks transitions. The operator still selects the case. The planner selects its investigative actions.

A standard connected case allows 16,384 tokens and reserves 4,096 per attempt. The request is capped at 3,072 UTF-8 bytes, with 256 output tokens and a 64 KiB response limit. Input bytes are a conservative size check, not an exact provider token count. Successful calls settle against reported total tokens. A failed or ambiguous response retains the reservation. The same model is never retried automatically for a failed decision.

The adapter requires a free model variant and sets [provider routing](https://openrouter.ai/docs/guides/routing/provider-selection) maximum prompt, completion and request prices to zero. Provider fallback is disabled. The request timeout is bounded by the remaining execution window and the per-call limit. A pricing mismatch stops the case. These controls do not limit separate Sprite infrastructure charges.

An optional ordered list of up to two other free models applies to both editorial selection and investigation. Each switch reserves a fresh attempt against the same limits. A transient gateway failure, an unavailable model or a malformed tool call can advance the list. Authentication, billing, cancellation and storage failures stop execution. The selected replacement stays active for the rest of the invocation. On a later wake the primary is tried first, with the original journal and remaining budget. No search is repeated by this policy.

### Adaptive web research

For `investigate`, both the launcher and the executable require an explicit `--tavily` flag. The launcher resolves `sprite-env connectors find tavily` only with `--tavily` and passes the discovery document as `MUA_TAVILY_DISCOVERY`. Use the [Sprites gateway](https://docs.fly.io/sprites/sprites-2/connectors) with the Tavily API key connector. Restrict access to the intended Sprite, `GET /usage` and `POST /search`. The shared transport rejects redirects, caps responses at 64 KiB and omits provider payloads from errors. The [search adapter](https://docs.tavily.com/documentation/api-reference/endpoint/search) posts only to the discovered gateway's `/search` path. It selects basic depth, up to two results, no generated answer and a timeout of at most 15 seconds.

Application allows a web mission only after explicit opt-in and admission. Each search consumes two journal entries. A committed reservation precedes the HTTP request. A second checkpoint retains the outcome. If the process loses a response, the next invocation records the uncertainty and never automatically repeats the request. Normalized duplicate queries are rejected. Up to 52 journal entries allow intake, 25 basic searches and a terminal decision.

The model sees untrusted excerpts with stable one-based IDs and source hosts. The application never follows result links. It deduplicates URLs, validates citation references and permits a provisional conclusion only with recorded evidence. Empty results allow a distinct follow-up query or abstention. The raw provider response stays out of storage and manual investigations stay private.

When a duplicate search stops a ballot investigation, the lease holder records the blocked step in the existing case checkpoint. The next wake can recover after the diagnostic log rotates. Older cases can still use a matching terminal incident for the exact pending step. If the file contains a distinct source acquired after screening, only a cited ruling or a reasoned abstention remains available. This review needs no Tavily connection. An incident followed by a model switch does not trigger the rule. The marker adds no search, debit or journal step and expires on the next accepted checkpoint.

### Shared research budget

The [Tavily usage endpoint](https://docs.tavily.com/documentation/api-reference/endpoint/usage) supplies account consumption and key limits before each eligible search decision. Each [basic search](https://docs.tavily.com/documentation/api-credits) costs one credit. The case journal limits lifetime reservations to 25, including uncertain attempts. A failed quota read stops before any new model call or search reservation.

The UTC monthly ledger uses the lower of the plan limit and 1,000 credits. Deduct a 10% reserve rounded up and reported usage. Apply any tighter key balance. Reconcile by taking the lower of that result and the remaining local balance. A delayed provider reading cannot restore an already reserved credit. This assumes one shared database and one stable provider account. The ledger cannot coordinate with external consumers.

The shared daily remainder is `max(0, floor((balance + spentToday) / daysLeftIncludingToday) - spentToday)`. For a fresh 1,000-credit plan in a 31-day month this gives 29 shared credits on day one. One investigation may use up to 25. Unspent capacity remains in the balance. A new search requires sufficient case tokens for the current decision and a subsequent evidence review. The planner sees the minimum of case, daily, tool and step capacity. If the daily budget is depleted, an empty case pauses. A case with evidence can still conclude or abstain.

The SQLite transaction that appends a query also rechecks and debits the shared ledger. Concurrent workers may observe the same estimate, but only one can reserve the last credit. No network call runs inside a transaction. The migration adds `research_budgets` without changing prior cases. Back up the database before upgrading. A rollback drops this table, so restore the matching ledger before resuming research in the same month.

All metered planner attempts share a local ceiling of 45 per UTC day. This leaves headroom under the [OpenRouter free model limit](https://openrouter.ai/docs/api_reference/limits). Upstream rate limits still apply. Only web-enabled cases allow 27 full reservations of 16,384 tokens each (442,368 total). Actual token usage settles after successful calls. Web requests are bounded to 14,080 bytes and 1,536 output tokens.

Whenever search is offered, the planner sees every query checked by the duplicate guard, including any inconclusive screening query. The adapter preserves all source IDs and finds the largest common excerpt limit that fits the encoded request, cutting only at Unicode scalar boundaries. If the history still cannot fit, it prepares a final review locally using only already eligible decisions. It validates the response against that narrower set of tools. This requires no additional provider call.

## Office of Public Communications

`PublicCommunications` owns a transactional outbox. A new open ballot inserts an opening event in the same transaction as its schedule and Treasury charge. Direct selections have no voting notice. A new decree inserts a second event with its database publication ID. Each event has a stable, unique key. This also covers recovery of an investigation that finished before its worker could publish. A rollback removes the event along with its source record.

The optional second command in `Scripts/daily-cycle` preserves the primary command’s exit status. It processes at most two events per wake. The opening expires at closure and the decree notice expires after 24 hours. A missing channel disables the worker. When enabled later, it can still process unexpired events. No web route dispatches a notice.

`PrepareCommunications` reads public questions in ballot display order, the certified decision and recorded expenditure. It never includes provisional results, private evidence, voting credentials or the Ministry’s prior ranking. Drafts use existing records and consume no model or search credits. Links use only the configured HTTPS origin.

The additive `AddCommunicationDelivery` migration leaves existing publication grants empty. Each new event records the configured channel and its maximum delivery mode. The worker also requires public mode and a matching channel at delivery. A channel mismatch defers delivery. Without a grant or with publication switched off, the worker can only create drafts. The reservation transaction rechecks authorization and expiry. The manual `draft-communications` command always saves drafts.

`BufferDestination` verifies the exact LinkedIn Page through the Sprite gateway. Before a public submission, `PublicRecordCheck` requests the linked page without credentials or redirects and requires HTTP 200 with the expected canonical URL. Failed read checks back off for five minutes, thirty minutes, then three hours.

After reservation, the worker sends one of two fixed GraphQL mutations outside SQLite, binding text and channel as variables. Drafts require `saveToDraft: true`, a draft status and no delivery timestamps. Public submissions require automatic `shareNow` delivery and an accepted status. Both paths require a matching channel, a valid post ID and no GraphQL errors. The private ledger distinguishes drafts from submissions. Final delivery remains visible in Buffer. An uncertain result requires manual review to avoid duplicates.
