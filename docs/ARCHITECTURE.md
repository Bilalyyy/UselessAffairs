# Target architecture

The package declares Vapor, Leaf, Fluent and FluentSQLiteDriver. The public site serves the decree register and accepts ballots and, in session mode, citizen motions. SQLite checkpoints support recovery across scheduled wakes. The worker uses OpenRouter through a Sprite connector. See the [engineering standards](ENGINEERING.md) for layers, ports, adapters and security controls.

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

Each scheduled invocation of `daily-cycle` advances the current edition and handles one due investigation. The application reuses the existing edition, ballot, queue and investigation journals. Daily scheduling uses the existing tables. Quarter-hour scheduling adds an appointment register. Both modes exit after each wake.

1. Read the latest ballot without its signing key. Reuse the ballot for the current edition. Skip selection if an earlier vote occupies the entire window.
2. If the edition needs provider calls, check for an overdue investigation first so the winner has priority on the shared budget. Resume the current edition, or reuse its frozen shortlist. An empty final slate remains empty. A previous vote may continue during selection.
3. Open a three-candidate ballot when the previous deadline permits. Direct selection requires voting to be explicitly disabled. Recheck the edition and overlap in the same transaction that enqueues the winner. A new day never opens an abandoned edition automatically.
4. If no earlier job was attempted, check the queue after opening. This also handles direct selections with no voting period. The existing case lease, source checks and publication transaction apply. A selection failure still allows the queue to advance before the command reports failure.

The launcher resolves paths relative to the installed release. Connector discovery is validated only when provider access is needed. The application can open a prepared ballot or publish an already completed case without remote calls.

### Isolating a blocked investigation

Each claim commits a retry deadline before opening the file. A scheduled wake records a case failure and continues with independent business. A sealed decree has a separate publication turn. A failed release cannot roll back the claim or voter marker cleanup. The standalone `investigate-due` command still reports the original error. Cancellation and unexpected storage failures interrupt the wake.

Shared quota limits, provider errors and lease contention keep the normal retry schedule. A case that cannot afford another primary reservation under its own cumulative ceiling is suspended, as is a case with no remaining steps or tools. An inconsistent stored file is held for review. Selection and archive maintenance skip its private edition before decoding. The public questions still count as precedents and any recalls remain consumed. A newer claim or a live lease prevents stale suspension. No suspension publishes a decision, clears evidence or refunds a reservation.

Run the additive `AddCaseSuspension` migration before starting the worker and HTTP service. Existing rows remain eligible. Suspended cases stay on their consultation reports and leave the active docket. Inspect them privately with `SELECT day, suspension FROM consultation_schedule WHERE suspension IS NOT NULL;`. After correcting the underlying problem, pause workers, back up the database and clear only the affected row's suspension. Its original checkpoint, costs and retry deadline still apply. Reverting the migration removes all holds, so restore a matching backup to preserve them.

### Quarter-hour schedule

With `PUBLIC_CONSULTATION_SCHEDULE=sessions`, the next UTC quarter hour is the next ordinary closing time. The edition key is 1,000,000 plus the number of elapsed 900-second intervals since the Unix epoch. Existing daily keys, votes and investigation IDs retain their meaning. Use the closing date for the three-day cooling period and 30-day retention period. The reserve office still gets at most one job per UTC date.

| UTC minute | Preferred proceeding | Assignment |
| --- | --- | --- |
| 00 | Ordinary | Ballot winner |
| 15 | Appeal | Oldest citizen filing |
| 30 | Clarification | Oldest citizen filing |
| 45 | Ex officio | Oldest ministerial referral |

Citizen appointments share both seats regardless of type. A filing carries a stable ticket, a typed procedure and a published decree ID. Reusing a ticket for the same request returns the same booking. The next booking accounts for pending requests, including missed appointments, and skips an ordinary selection already in progress. The first editorial reservation also checks for appointments in the same SQLite transaction. Vacancies revert to ordinary proceedings. The parliamentary worker and gallery follow the actual consultation and check for a hearing called in that sitting. [Parliamentary proceedings](PARLIAMENT.md) run as a separate command on the same wake, between the official cycle and communications.

Only the current sitting can call a filing. After an outage the oldest pending request keeps its original appointment and receives a separate actual sitting. Each actual sitting is unique. A second wake reads the same assignment. An assignment records the handoff. The worker must still adjudicate the filing before an order can appear.

Each wake checks one overdue investigation before considering a new ballot. The worker recalculates the next deadline after that work. A five-minute delay leaves ten minutes until the next boundary. Less than 60 seconds of voting time defers the opening. Missed empty windows expire without generating a backlog. The case card displays a delay once a full sitting has elapsed since closure.

`CreateSessionAppointments` stores bookings and assignments. `CreateOpenDecisionDays` indexes exceptional open decisions at the final investigation checkpoint to preserve the 30-day interval without loading thousands of journals. Older daily journals still participate in this check. Both migrations are additive. Reverting them removes the new records. Restore a matching backup and schedule before reverting a trial.

### Pacing and publication

The worker uses a UTC grid. The first wake refers an ordinary winner or calls a scheduled filing. Five minutes into the sitting the worker may take one research decision with its receipt, hear a citizen motion or examine a ministerial referral. From minute ten it can finish ordinary research within the existing time and spending limits or retry a failed order. No process sleeps between milestones. A missed wake shortens the remaining work window. The original booking determines the deadline even when the actual hearing starts late.

The additive migration `AddSittingPublication` marks a completed investigation on the consultation queue and adds a pending result to each order docket. The ordinary journal remains the sole copy of a prepared decree. The next quarter-hour wake releases sealed work before new business. Pending orders are excluded from inference, including after the lease expires. Citizen rulings are released before checking the revision of any sealed ministerial review. A superseded review closes privately. No release consumes a model call. Back up the database before migration and restore the matching snapshot when reverting a trial with sealed work.

The session-only `/sittings` page lists confirmed business, provisional seats and recent public decisions. The live fragment is read-only and uncached. Visible pages check it every 30 seconds and at the next boundary using server time. The refresh preserves keyboard focus and open reasons. It never replaces a voting form. The public board does not name the subject of an internal review until an order is issued.

## Citizen proceedings

With voting enabled in session mode, the decree page offers two motions. The Court can affirm, vary or reverse a ruling. The Office can only clarify the original decree. Both work from the same immutable text, even if a previous order exists. The order appears alongside that decree and has no separate ballot or social notice. Other schedules display existing entries without accepting new ones.

The POST route accepts only an empty same-origin form and an allowlisted path. With a configured public origin it checks the exact Origin header. Otherwise it requires same-origin Fetch Metadata. A process-local throttle limits bursts. These checks do not establish identity. The durable limit is one collective filing per publication and motion. The action accepts neither personal identifiers nor a suggested argument. In one SQLite transaction it verifies that the full decree exists, allocates a ticket and books the shared citizen queue. A repeated filing returns the existing appointment, including after closure.

The oldest called filing takes priority on a wake without an ordinary investigation report. A reservation checks the released model allowance, journals one deliberation against the original investigation and leases the attempt for 150 seconds. The free-only connector receives the original question, decision, reasons and any fictional exhibit. The Court challenges an assumption and rules on an overlooked consequence, even when affirming the result. Only clarifications include the original debate and rebuttal, so the Court develops a fresh objection independently. It has one permitted tool and a 120-second timeout. No web search is performed. The worker validates the disposition, length and plain text before publication. Appointment identifiers and provider errors stay private.

There is at most one citizen attempt per wake. A later wake can resume a called filing outside its assigned quarter hour. An expired attempt remains charged. The attempt number fences late replies. Only a transient model failure or invalid response permits another attempt, up to three reservations in total. An authentication, billing or price failure closes the entry without an order immediately. Exhausted attempts also close without an order. A local quota pause consumes no attempt. Reverting the additive migration `CreateCitizenFilings` drops the filing register. Restore a matching backup before reverting to prevent orphaned bookings.

## Ex officio review

In session mode the worker prepares one examination for the :45 sitting. The Office of Ministerial Consistency reads up to 32 recent decrees and the files touched by the last 32 signed citizen orders. It gives priority to files with both an appeal and a clarification, then to those with one order, breaking ties by publication ID. A related decree with overlapping title terms may supply one additional comparison. The model receives the related question, its ruling, signed citizen decisions and earlier public corrective orders. If an appeal varied or reversed the related ruling, the appeal replaces the original passage in the comparison. Each citation links to the specific section of the decree it quotes. The bounded window is a sample of the register. An empty seat returns to ordinary voting.

A decree and its signed citizen orders are immutable. Each of the two citizen motions can produce one answer, so the number of answers identifies the revision. A unique publication and revision pair prevents duplicate examinations. A new citizen order can reopen the file. A review cannot trigger itself. The appointment and review are booked together before selection seals the slot. A delayed review resumes after ordinary winners and citizen hearings, with the same pacing, case ledger, 150-second lease and three-attempt ceiling. A new citizen order on the primary file retires an obsolete attempt privately. Its debits remain on the ledger. The new primary revision receives its own attempts at a later sitting.

One free model call per attempt examines adopted passages, including any previous corrective orders. The model can explicitly find no grounds or propose an order for a contradiction or an unintended consequence. An order cites up to three distinct passages, including one from the primary file. A contradiction requires at least two. A changed ruling and its predecessor alone do not establish a contradiction. The appeal controls the amended terms. A clarification interprets the original ruling and cannot undo the appeal. The application checks the IDs and text limits, supplies verbatim quotations and builds links locally. The model is responsible for interpreting the texts. No external search, citizen input, new decree, ballot or social notice is involved in the review itself.

The additive migration `CreateMinisterialReviews` stores the ticket, version, optional related record, lease, attempts and private outcome. The migration `AddReviewRejection` adds a nullable code for the next attempt. After a validation failure the next model receives a specific correction derived from that code. Rejected text and provider errors stay out of the prompt. The last correction survives a transport failure or interrupted attempt. A later rejection replaces it and closing the revision clears it. A dismissal may carry a private plain-text reason of up to 1,200 characters. Earlier dismissals without reasons remain readable.

The additive migration `AddRelatedReviewRevision` records how many signed answers and published corrective orders accompanied the related decree. Earlier sealed reviews saw only the original related ruling, so a missing count means zero. Both files are checked in the debit transaction, when accepting a reply and when releasing a sealed order. If the optional comparison is unavailable before reservation, a fresh brief can proceed on the primary file alone. Losing that comparison after reservation invalidates the resulting order. A comparison that changes between attempts is refreshed within the original attempt limit, without carrying over obsolete rejection guidance. An order based on evidence that changed during inference or before release is retired privately. A change to the comparison alone does not grant another review of the same primary revision.

Only issued orders appear on the decree page. Dismissals, superseded reviews and failures produce no public entry or review date. Every reserved attempt still counts as a deliberation. Restore the matching appointment database before rolling back a trial.

## Daily topic selection

The Paris schedule assigns the next 09:00 deadline to an edition keyed by its closing date. The same edition survives the UTC budget reset. The first wake at or after 09:00 targets the next deadline. Reservation and opening both recheck that boundary. An existing ballot keeps its original ID and exact deadline, including a ballot opened under the previous schedule. Duration mode retains the UTC selection day as its key for demos and manual runs. Stable candidate references combine the edition number and the zero-based candidate index. The immutable ranked shortlist preserves the recommendation for a future vote. Only finalists enter the repetition archive, including those that never win.

The Founding Commission supplies twelve authored motions with permanent references. The first new edition draws up to eight distinct motions from this catalogue, skipping conflicts with earlier finalists. A full batch starts directly at review. Subsequent editions aim for two founding seats, then one, then none. Mixed rounds request exactly enough autonomous proposals to complete eight. Supplements are entirely autonomous.

The first reservation freezes the target. The last opened consultation determines the next target. A full slate of three ordinary candidates reduces the target by one. Appeals, recalls and abandoned editions do not advance the handover. The target is a preference when eligible motions are scarce. The first ballot after an upgrade starts the handover without altering earlier editions. Founding references travel with the question through opening, reserve work and recall. Optional fields in the existing JSON journal preserve earlier records.

A fresh batch normally takes two OpenRouter calls. A full batch gives the generator two everyday starting points, three distinct fields drawn at random and three free choices. Shorter batches keep at least one free choice. The adapter shuffles these suggestions and supplies no example questions or prior ballots. The reader weighs curiosity about the ruling and variety in both subject and humour. Ideas, expressions and ordinary situations are equally admissible. These preferences impose no quotas on the ballot.

The working edition retains proposals and assessments until a ballot opens. Swift validates titles independently and excludes copies of founding motions. A short first batch can proceed with at least three valid questions, including any founding nominations or stock entries. A supplement can contribute a single question. If the model interleaves the supplied cues with questions, the adapter removes only exact labels in the expected order. Excess proposals are rejected. Only the transaction opening a consultation enters its ballot in institutional memory. A missed opening leaves the selection costs in the Treasury and creates no precedent.

The reader sees questions in shuffled order with temporary IDs. It assigns a distinct rank to each question and explains its verdict. The adapter restores the original IDs and sorts by explicit rank. Duplicate or missing IDs and ranks invalidate the response. A malformed reason excludes only its candidate. Harmless questions of classification are admissible. A safety veto requires a concrete risk.

Swift retrieves up to two precedents per question from past ballots and any earlier batch in the edition. Apart from near copies, matches must share at least two substantive words. The reader must cite a numbered precedent for the same dispute and explain the overlap. An unsupported duplicate claim leaves the question eligible for appeal. Swift independently blocks near copies and records the matched question and edition while selection is in progress. Semantic matching remains heuristic. The engine rejects conflicting combinations and respects the reader's ranking after filling any founding seats.

The selection use case has no web search dependency. Research starts with the elected question. Six model attempts per edition remain the ceiling for retries and one optional supplemental batch. The desk tries recalls and appeals before requesting more questions. A recoverable supplement failure leaves earlier reviews available. Each call reserves 16,384 tokens with at most 3,072 output tokens. The SQLite debit and edition checkpoint commit together. Revision checks and a 150-second reservation protect a call lasting up to 120 seconds. No network work runs inside a database transaction.

The additive `CreateTopicEditions` migration leaves existing cases intact. Back up SQLite before migrating. Reverting drops the editorial archive. Restore the matching ledger and archive together before re-enabling selection.

### Institutional memory

The `InstitutionalMemory` port separates all-time precedent searches from the 30-day rotation window used by legacy appeals. A new selection reads the latest opened edition ID for its checkpoint. Earlier proposals in the same edition remain private and follow archived ballots when scores tie.

The SQLite inverted index maps each distinct comparison word to a ballot ID and position. Separate keys cover legacy subjects and research queries. The original slate supplies the full question. For a candidate with *n* distinct words, a near copy must share at least ⌈0.8 × n⌉ words because the union contains at least *n*. The filter can subtract one required hit per omitted common word. If that leaves no required hits, it uses all words. For the reader, two shared substantive words also suffice to reach Swift. Swift applies the exact similarity and conflict rules to the resulting candidates.

Fluent manages the ballot transaction and the migration reads. SQLKit handles the composite primary key without a row ID and the weighted batch lookup, which Fluent cannot express directly. The query binds the batch as JSON and groups posting hits before retrieving topics. Swift retains the best two references in ballot order for each question. A recall may disregard its original edition, so conflict checks retain witnesses from two distinct editions when available. A revision excludes only its own original question. The worker saves a locally valid draft before checking the index. If the lookup fails, the next eligible wake checks the saved draft again before reserving a comparison call.

`CreateTopicIndex` backfills recorded slates in batches of 64, skipping provisional selections and private edition payloads. Indexing and ballot opening commit together. Reverting the migration drops only the derived index. Stop the worker before reverting and reapply the migration before resuming indexed selection, especially after any writes by an older binary. Changes to comparison tokenization or key normalization require a rebuild.

Run `swift test --filter InstitutionalMemoryTests` to check equivalence, including a rebuild. The optional `MUA_TEST_TOPIC_SCALE=1 swift test --filter TopicIndexScaleTests` compares eight lookups across 100,002 synthetic candidacies in memory.

### Unseen candidacies

After the founding handover, selection draws from up to 20 distinct unseen questions. An edition contributes through the third UTC date after its edition date, regardless of the number of intervening ballots. This bounded projection uses existing SQLite editions and revision decisions. It has no separate archive. Unopened slates, authored motions, legacy assessments, finalists and previously reused candidates cannot replenish the stock. Duplicate, unsafe and unsuitable verdicts never enter either the stock or the revision queue.

Admissible questions precede alternates. Original rank and then seniority break ties. The Ministry checks the ballot archive and removes near copies before allocating places. Three admissible questions seal an ordinary ballot without connector discovery or a Treasury debit. One or two are frozen with the first reservation and precede the newly ranked batch. Only fresh proposals go to the reader. A full batch still requests eight questions to replenish the stock at the same call cost.

The edition stores the origin edition and candidate index for each reused question. Selection records the latest ballot reviewed at the first reading. Opening checks all subsequent ballots in the write transaction, including any manual openings. Stock draws also require their original ballot. Only a recall may repeat its own original appearance. A successful opening consumes these origins and enters the questions into public ballot history atomically. An abandoned draw remains available. Only a validated complete stock ballot can start a winning investigation with zero selection attempts. After an interruption, an already reviewed batch can also be finalized locally without connector access.

### Editorial retention

Opening a ballot removes rejected proposals, their reasons and their duplicate references in the same transaction. A compact edition maps the remaining topics to their original candidate IDs. It preserves the rank of each unseen proposal, each finalist’s review and any relevant evidence. Historical search debits survive removal of unused receipts. The inaugural two-choice ballot retains its special appeal rights for the original 30-day period.

After a successful daily cycle, the worker cleans the stock and processes at most 16 older editions in a separate transaction. It keeps up to 20 ranked entries plus any source needed to finish a pending revision. Entries from Monday remain eligible through Thursday UTC and expire on Friday even if no further vote has opened. An already frozen slate can cross that boundary. Its opening still checks for duplicates in every intervening ballot. Maintenance removes superseded unopened selections only after a later poll opens and checks for active reservations and queued cases. Public ballots, finalist history, decrees and Treasury entries survive cleanup. A cleanup failure emits a warning and can be retried on the next wake.

The additive migration AddTopicArchiveStage marks existing records for gradual cleanup. Back up SQLite before upgrading. Reverting the column cannot reconstruct discarded text. Restore a pre-upgrade backup before running a binary that assumes candidate IDs are contiguous array positions.

## Appeals and the National Reserve

The Appeals Office first considers ordinary nominations, then eligible recalls and finally the reader's alternates. Unsafe, unsuitable and duplicate verdicts are final. It checks combinations of three to avoid vacancies caused by an incompatible leading pair. An incomplete slate cannot open a public vote. Historical assessments remain readable under their original rules.

The reserve is reconstructed from the preceding 30 edition dates in one SQLite snapshot. In session mode, eligible runners-up take priority over entries still cooling down or awaiting revision. Within each group, ranking follows share of accepted votes, original place on the sealed slate, then recency. A poll without votes contributes zero support. The list keeps up to 20 distinct questions. After three days a question can return once. A second appearance consumes the recall, even if the vote is still open. A provisional nomination only consumes it when the poll opens. Winners can return only following a published ministerial abstention and an approved new formulation.

The frozen edition records each exceptional admission and any reusable receipt separately from the current day's paid checks. The ballot carries the admission route and original candidate reference only. Existing ballots and investigation journals decode unchanged. No new migration, scheduler or provider is required.

### Inaugural consultation

The first two-choice public ballot predates the Appeals Office. For the remainder of the 30-day window, unheard submissions from that ballot can fill vacancies only after admissible current appeals. Legacy scores do not outrank submissions reviewed under the current rubric. The original ballot options are excluded. The first consultation is identified across the full register, so a later ballot cannot inherit this exception when the window moves. The original ratings and unsuccessful research attempts are preserved. A deferred appeal takes no reserve seat and counts as a first candidacy only when it stands. The usual archive checks prevent reuse. All subsequent public ballots contribute only their eligible runners-up to the reserve.

## Office of Institutional Deterioration

With a ballot already open, the Office gives the highest-ranked unseen alternate one opportunity for revision. An approved revision enters the ready stock. An inconclusive or rejected attempt cannot promote the original. When there is no unseen alternate, the Office selects the highest-ranked untouched National Reserve entry. The writer receives the original question and the reader’s private comment. A separate reader compares the two questions without seeing the comment or authorship. Presentation order alternates by day. Only a clearly preferred draft about the same premise can be adopted. A tie, unsafe wording, changed subject or duplicate leaves the original untouched.

An open debate needs a distinct new angle and stays ineligible until approved. Failure removes it from consideration. A new draft keeps the original votes, place, waiting period and founding attribution. It cannot carry over the previous wording’s research or arguments. The archived ballot and decree remain unchanged. Existing sealed approvals are still readable. A pending draft from the numerical rubric receives no new comparison call.

`CreateReserveRefinements` adds one record per UTC workday and a unique origin day and candidate pair. Each reservation rechecks the open vote, outstanding cases, UTC date, closing deadline and shared balance in the transaction that posts its Treasury entry. The first reservation requires funding for both calls. For a same-day closure the budget protects 27 calls for the winning case. No search, model fallback or additional automation is used.

Daily schedules require an idle wake and enough time for the full revision. During quarter-hour sessions, the Office can also work once a decree, citizen order or ministerial review is sealed for publication. Active investigations and called hearings awaiting a decision retain priority, including between retries. The Office leaves at least two released calls available and checks for more than three minutes before each step (a two-minute request timeout and a one-minute margin). If only the draft fits, comparison waits for another eligible sitting. All remaining steps must still fit before UTC midnight.

A saved draft may resume comparison on the same day if capacity remains. If a ballot has since recalled the original candidacy, the Office retires the draft before charging for comparison. A response arriving after UTC midnight cannot revise the next day’s reserve. A call of uncertain outcome remains charged and is never retried. A rejected or interrupted attempt leaves the original intact. Each attempt has its own Treasury reference `refinement-<UTC day>`. The Treasury reports monthly commitments from the journal independently of the editorial outcome. The Office retains the decision history in SQLite. Back up SQLite before migrating. Reverting drops the editorial decisions and drafts, leaving published ballots unchanged.

## Public consultations

The `consult` command reads a completed editorial edition and freezes its candidate IDs, questions, prior ranking and exact deadline. Only the CLI can open a ballot. The additive `CreateConsultations` migration creates the ballot and participation tables. Back up SQLite before upgrading. Rolling it back drops all votes, keys and reports.

The voting window is half-open. The server samples time inside each write transaction, including retries. Only valid submissions before the deadline can change counts. No background timer is needed. After closure the report is a deterministic projection of the frozen totals. A late wake cannot reopen the poll. The browser countdown is informational.

The public report shows UTC dates and times to the minute and includes the prior recommendation only when it differs from the winning matter. After closure, a read-only snapshot marks selection, referral, inquiry and publication. A case record confirms referral. Only Treasury entries for the investigation itself count as inquiry activity. A live lease indicates active examination. Once published, the report links directly to the decree, even after it moves off the first register page.

Between attempts, the report may show a prepared notice matching the latest unresolved incident in the current sitting. Daily exhaustion requires confirmation from the current UTC ledger. The view receives only public categories. Refreshing it never invokes a model or advances the case.

While voting is open, the consultation index keeps the preceding selection and its progress above the new ballot. Its report and any published decree use the preceding consultation’s identifiers. Only the open ballot can issue voting credentials. Individual consultation pages retain their own register.

Between ballots, the index displays a notice above the latest report. A visible waiting page checks `/consultations/availability` every 30 seconds without credentials. The uncached response is either HTTP 204 or the number of a ballot confirmed open by the server. On confirmation the index reloads once, so the signed cookie, participation check and form all come from the same request. No availability checks run while a form or receipt is displayed. A vote submitted from the index returns there, and the index follows the next ballot after closure. Numbered pages stay with their own consultation.

A visible, unfinished case normally refreshes once a minute through a read-only Leaf fragment at `/consultations/<day>/progress`. The request omits credentials. Only closed polls with a known case return a fragment. The browser replaces only the matching progress panel, backs off after failures and stops on publication or administrative suspension. Returning to the tab or reconnecting to the network triggers a fresh check while the card is visible.

On entry, the current status appears immediately while the rail traces confirmed milestones once, at 1.5 seconds per segment. On an open page, each completed milestone carries a short retrospective notice from the server. If a refresh crosses several steps, the card shows them in order for at least nine seconds each. A newer snapshot preserves time already spent on the visible step. The decree link is available immediately. Suspension, hiding the tab or enabling reduced motion ends the sequence and shows the latest confirmed status. The presentation never delays publication or makes additional requests.

The card uses server time to count down to a scheduled review, release of funds or publication. It checks the register at the deadline. If a decree is still sealed, the browser checks every five seconds for the first minute of delay, or every fifteen seconds after a failed check. Only a confirmed register entry advances the card to Decree. The Clerk’s remarks rotate locally every 25 seconds. Reduced motion disables the rotation and the highlight without stopping status updates.

Each consultation uses an independent random signing key persisted privately in SQLite. The browser receives an HTTP-only, SameSite Lax cookie, also Secure and host-prefixed outside development and tests. Form tokens and participation markers use separate HMAC contexts. No candidate is attached to an individual marker. SQLite atomically inserts the unique marker and updates aggregates. A repeated marker increments the duplicate counter without changing the vote. Invalid choices do not spend voting rights.

The participation table belongs to the only ballot allowed to be open. Each queue check reads the latest deadline and clears the table once that deadline has passed, even during a retry delay. Opening a subsequent ballot also clears the previous markers before inserting the new ballot. Both paths run inside SQLite transactions. A late worker always checks the latest ballot, even when investigating an older one. This also covers existing markers without adding a link to an edition or a timestamp. Aggregate counts and integrity statistics remain in the ballot. After restoring a backup, run the scheduled check before reopening traffic.

Only authenticated form submissions reaching the open ballot count toward reconciliation. The action caps bodies at 2 KiB and throttles verified requests per process in 60-second windows (five per marker, 300 total). Invalid credentials, late requests and throttled traffic are excluded. This is a browser-level control. It cannot establish human identity.

The report flags every accepted vote within a fixed ten-second interval containing at least six accepted votes, measured from opening. It recalculates the winner without those votes, using the original ranking for ties. This is a sensitivity analysis, not a fraud estimate. No flagged ballot is removed from the official count.

## From ballot to investigation

Opening a consultation writes its deadline to SQLite in the same transaction. The schedule migration also queues earlier ballots. A worker claims the oldest due entry and defers its next attempt by five minutes before loading evidence. This lets later ballots proceed if an edition is incomplete. The existing renewable investigation lease protects execution. A final checkpoint lets the next worker publish a pending decision without calling a provider.

The case ID is `consultation-<selection day>`. The worker checks the winning question against the frozen shortlist. New questions begin with an admission and no evidence. If resources permit, the planner first checks the factual premise. The case ceiling remains 25 searches, subject to shared limits and the [stopping rules](#adaptive-web-research). The Clerk submits two self-contained briefs for incompatible outcomes on the same facts. Swift draws their order at random and saves both briefs and the draw in a single journal step.

A separate request gives the Minister the question, evidence and anonymous positions A and B. The Minister selects a position or issues a distinct order and answers the strongest objection. Swift restores the public designation from the saved draw. The letters belong only in the private choice field. Before validation, explicit references in the order, reasons or reply are mapped to the motion or opposition using that same draw. New journal entries reject unresolved labels. A retry uses the same briefs and order without repeating research. Each call has its own reservation. Earlier decrees with inline arguments remain readable. The runner and publication replay check that the arguments are present, distinct and within bounds. The model is responsible for their meaning. An uncited ruling is explicitly marked.

Earlier winners retain their opposing briefs and any verified receipt. Unsuccessful screening queries remain excluded, and historical screening reservations still count against the case allowance. Each selection attempt reduces the local model allowance without another ledger debit. Existing cases without a debate follow their original factual rules.

## Decree publication

The scheduled worker publishes only completed consultation cases. The decree page presents the competing arguments as **Motion** and **Opposition**, followed by the **Ministerial decree**. These headings leave the original debate and decision intact. The agent may favor either argument or set a different rule. The system prompt asks the Minister to justify the chosen order by reasoning rigorously from an absurd premise. The `reply` addresses the strongest objection. Older rulings remain readable without the response field.

Ministerial abstention is a public decree with position `open`. It is available only at final review, with research closed and at least one fresh source cited. The Minister must explain the conflict and propose a condition for reconsideration. No abstention is scheduled. The planner and the SQLite checkpoint check the 29 neighbouring edition days in both directions. This includes final judgments awaiting publication and prevents delayed workers from bypassing the interval. Legacy withheld decisions remain readable and do not enter reconsideration.

The operative order may use up to 640 Unicode scalars. It should be concise and enforceable, with exceptions or conditions only when they sharpen the ruling. Each side of the debate has a limit of 480. Standalone factual summaries retain their 240-scalar limit. The writing target for the justification and the reply is at most 640 each. Validation allows up to 1,000 per paragraph. The provider adapter collapses whitespace before validation and never truncates a submitted argument. The incident log distinguishes length, empty paragraphs, control characters, links and repeated text without storing the rejected prose. The application rechecks the transition history against the winning case and resolves one-based citations against the recorded URLs in first-seen order. Withheld decisions list the sources examined separately from the reasons for uncertainty. Citation validation checks references, not the factual accuracy of a conclusion.

The worker writes an immutable public snapshot and removes the schedule entry in one SQLite transaction. The unique reference `MUA-DEC-<selection day>` makes retries idempotent. A conflicting publication or a missing justification leaves the case queued for review. No publication is inferred from an older journal without reasons. The register reads published snapshots, attaches recorded commitments in one batch and retains support for earlier title-only entries.

The register serves five decrees per page. Fluent bounds both the count and the ordered page query by the highest publication ID observed at the start of browsing. The `through` parameter carries this bound across links so new entries cannot shift earlier pages. Cards, the Ministry homepage and electoral reports link directly to `/decrees/<publication-id>`. The detail query reads only the published record with that identifier. Treasury reads cover only the displayed cases.

The consultation register serves five cards per page, newest first. On the index, the current ballot and the preceding featured case remain above the register regardless of the archive page. A numbered report excludes only its own ballot. Fluent applies these exclusions before counting and paging, without loading signing keys. The `through` parameter pins the newest eligible card while the live ballot and case can still change. Closed cards show the selected question and valid ballot count or indicate direct selection. Open cards omit live counts and prior rankings.

Canonical links omit the browsing bound. Numbered reports keep their consultation URL, as does the latest consultation on the first page of the index. Older index pages use `/consultations?page=N`. When `PUBLIC_SITE_ORIGIN` is configured, the sitemap lists public pages and the latest 20,000 identifiers from each register. It never reads draft editions, ballot contents or request host headers.

Both `page` and `through` accept positive integers. Malformed values return HTTP 400. Missing pages and unknown or excluded register IDs return HTTP 404, including gaps in either sequence.

### Register search

The native GET form submits only `q` to `/decrees`. Blank input restores the register. A new search starts at the latest publication and page links preserve both the query and the upper bound. Live sitting updates replace only the unfiltered results list, leaving the form alone. A search with no matches returns an empty first page.

The SQLite driver bundles FTS5. Fluent has no schema builder for virtual tables or native full-text predicate, so the migration uses SQLKit and the reader binds one `MATCH` expression. Each term is quoted to keep search operators literal. Alphabetic terms of three or more letters allow prefix matches. Fluent joins the matching rowids to published decrees, applying the bound and ordering on the index. It loads only the requested page of snapshots.

`CreateDecreeSearch` builds a contentless index from references, titles and the published decision, reasons, reply, debate and fictional filing. A mismatched snapshot contributes only its title and reference. The migration backfills existing entries and installs triggers in one transaction. Reverting drops only those triggers and the index. Reapplying rebuilds it from the register. `DecreeSearchTests` covers upgrades, subsequent writes, public fields, escaped input and stable pagination.

The route limits the encoded query string to 1 KiB and the search field to 100 UTF-16 code units. Control characters are rejected. A separate process-wide allowance admits 300 nonblank search requests per minute, including pagination, without tracking visitors. The query is visible in the browser URL. The controller removes it before Vapor logs an error. Search responses disable indexing and omit the referrer on navigation.

## Ministry directory

The shared Leaf layout provides primary navigation, a skip link and the institutional disclosure. A small script enables the compact menu on narrow screens. Without JavaScript all destinations remain available and native disclosure controls still reveal office designations.

All pages share a content security policy that permits local styles and scripts. Consultations, the decree register and decree pages with proceeding forms permit same-origin form submissions. The homepage and `/briefing` allow local images.

The briefing serves a local poster and transcript without querying the case database. Its player requests no preload and streams a versioned MP4 directly from Tigris. Only this page authorizes that media URL. The film documents a point in time and links to the original public decree for subsequent proceedings and current costs.

The footer links to `/legal`, a static disclosure with no database or provider dependency. The voting form links directly to the cookie section. The shared layout includes a satirical refusal notice on every page except `/legal`. It sits outside the voting form and reserves space below the footer. Without JavaScript the notice stays hidden and the disclosure remains accessible.

Closing the notice or requesting either receipt sets one dismissal flag in `sessionStorage` for the tab. The receipt remains readable on the current page. Reloads, subsequent pages and pages restored from the back/forward cache respect the flag. If storage is unavailable, dismissal still works on the current page. No choice or identifier is stored, no request is sent and the voting credential remains untouched.

The homepage (`/`) presents the Ministry directory. The register lives at `/decrees`. The old `/ministry` address and saved register links with `page` or `through` redirect to their new locations.

The directory reads one published decree. Its reference must match the snapshot before the selection day can identify a closed ballot and a Treasury statement. The ballot query omits the signing key. A missing journal or report leaves the corresponding figures absent. Model names in the directory are examples and do not come from private deployment configuration. Viewing the directory cannot wake an investigation or invoke an external service.

When the journal contains research reservations, the case summary shows posted amounts for deliberations and searches in Ministerial Dollars. The total includes any recorded parliamentary, electoral and publication expenses, itemized beneath the figures.

## Treasury

The Treasury reports three divisions in whole Ministerial Dollars (M$). The shared research budget authorizes provider calls. The Treasury cannot extend quotas. Provider billing remains independent. Token settlement, elapsed time, hosting, storage, quota observations and evidence reuse have no separate tariff.

- **General Administration** records M$ 250 when the register first inserts a decree, including a published decision to withhold judgment. Publication, its charge and removal from the queue commit together. A completed voice recording adds M$ 1 per started CPU second to General Administration. The case and gallery show the inclusive cost of proceedings. Only model reservations reduce the shared deliberation balance.
- **Public Consultation** records M$ 500 when a public poll opens. Disabled voting leads to direct selection without a polling fee. The first transfer of a closed result to a new investigation records one aggregate charge of M$ 10 per accepted ballot. This includes flagged votes once and excludes rejected submissions. A zero count produces no entry. A late transfer uses its actual UTC posting month. Public financial statements cannot reveal turnout while a poll is open.
- **Research & Investigation** records M$ 1,000 per model reservation and M$ 2,500 per search reservation across preliminary assessment and investigation. Only this division has a quota-based monthly authorization. Ministerial deliberations, parliamentary proceedings and institutional deterioration share the model ceiling. The monthly statement deducts parliamentary and refinement reservations from the ministerial line by both count and posted amount. The division total includes all model reservations once, plus searches.

The parliamentary clerk posts one deliberation per reserved intervention under the consultation identifier with phase `parliament`. Earlier clerk versions used phase `communications` under `parliament-<sitting>`. The reader includes those original entries in the case statement in posting order. The Gazette retains its separate communications journal. Neither publication nor replay posts a second charge for the debate.

Each reservation appends a timestamped row in the same SQLite transaction as the quota counter and the editorial or investigation checkpoint. The UTC month, day, resource and daily counter identify a single quota slot. A second unique index orders journal entries within a case. An attempt remains committed even when a provider fails. A fallback consumes its own slot. Replaying evidence or a completed case creates no entry. Stored amounts preserve the tariff in force at posting.

An edition uses the eventual case identifier `consultation-<day>` from its first editorial reservation. The winning case inherits the entire preliminary assessment, including rejected candidates. If no candidate qualifies, the preliminary commitments stay with the edition. Manual investigations retain their independent identifiers. A monthly statement follows posting dates in UTC. A case statement spans all months. Current monthly authority assumes 1,000 deliberations per calendar day and up to 900 searches after reserves. Unused daily slots expire.

Each civic service posts in the transaction that first performs it. The unique case and service pair protects against duplicate charges across retries and month boundaries. Civic charges have no provider slot. A statement reads both tables in a single transaction and sums the stored amounts. Division subtotals and case breakdowns are projections of the same postings.

The public statement exposes monthly aggregates. The register selects only the identifiers of published cases. Journal rows contain no prompts, query text, sources, model responses, individual vote timestamps or voter identifiers. Apply `CreateTreasuryEntries` and the additive `CreateCivicCharges` migration before restarting workers. Each ledger starts with new activity. Statements omit phases with no recorded entries. The previous executable can read its original reservation table but cannot post civic charges. Reverting either migration deletes its ledger. Back up SQLite consistently and restore both ledgers, counters and checkpoints together.

## Ministry commands

- `parliament` files the five interventions. The independent `record-parliament` command can narrate a completed sitting without a model connector. See [recording and playback](PARLIAMENT.md#recording-and-playback).

- `treasury <investigation>` reads a private case journal grouped by research reservations and civic services, in posting order within each group.

- `daily-cycle` advances the scheduled ballot and processes one due case on each wake.
- `select-topic` prepares an ordered shortlist for the current edition.
- `consult` opens the selected edition or reads its existing result.

Run one Swift project on a [Sprite 2 with a durable root disk](https://docs.fly.io/sprites/sprites-2/disks). Verify persistence across sleep, restart and cold shutdown. Keep the deployment self-contained, with no secondary Machine or PostgreSQL server.

- `serve` runs an [HTTP service that wakes on demand](https://docs.fly.io/sprites/concepts/services). Vapor, Leaf and Tailwind present cases, decrees, revisions, evidence and history. Public requests cannot start an investigation or invoke a model.
- `investigate` runs an operator-selected investigation.
- `investigate-due` starts or resumes one due consultation on each scheduled wake and exits when idle.

The [frontend and backend contract](ENGINEERING.md#frontend-and-backend) separates templates and assets from Swift controllers. View controllers render Leaf using dedicated view models. Action controllers have separate routes and never render views. The public write routes are `POST /consultations/:day/vote` and, in session mode, `POST /decrees/:publication/proceedings/:motion`. Case operations remain private to the CLI.

## Decision cycle

1. Acquire an expiring case lease in a transaction. Load the current step, any appeal, source versions and remaining budget.
2. Offer the model only the tools allowed at this step. Treat external content as untrusted data. Validate the tool name, schema, arguments, scope and limits before execution.
3. Swift tools retrieve approved sources and run deterministic calculations. Check results and trace every figure to its inputs and rule.
4. Record the action, validated arguments, result, provenance, timestamp, usage and new state. Reassess until the agent issues a decree, explicitly pauses or reaches a limit. Citizen review appends a separate order to the original decree.
5. Resume from the last confirmed checkpoint after interruption. Use a unique key per case, revision and step to prevent duplicates. Check lease ownership before writing. Reconcile uncertain external calls before any billable retry.

Separate orchestration, model access, tools, persistence and rendering. Share services where needed. Keep interfaces small and test with a simulated model.

## Local state

Use `runtime/data/ministry.sqlite` for Fluent, `runtime/sources/` for snapshots, `runtime/logs/` for sanitized technical logs and `runtime/backups/` for backups. Both commands must resolve the same persistent paths outside Public/. Keep the case history in the database.

Coordinate migrations before concurrent access. Keep transactions short and perform network calls outside them. Serialize writes and configure a SQLite busy timeout as needed. Account for WAL and SHM files. Use a consistent SQLite backup and test restoration.

## Connector and cost controls

Restrict the [OpenRouter API key connector](https://docs.fly.io/sprites/api/2026-12-01/connectors/create-an-api-key-connector) to the Sprite and required endpoints. Follow the [connector documentation](https://docs.fly.io/sprites/sprites-2/connectors). Inside the Sprite, run `sprite-env connectors find openrouter`, follow `usage_snippet` and use the returned `gateway_base_url`. Keep plaintext keys out of the repository and Sprite. Never set the Authorization header manually.

The startup configuration injects a planner factory into the CLI. Only an explicit `--openrouter owner/model:free` selects the network adapter. The launcher supplies `MUA_SPRITE_DISCOVERY` for that process. The adapter accepts connected discovery records on `sprite.internal/v1/gateway/`, derives the chat completions path from the gateway and usage example, and never executes example code. Redirects are disabled. Status errors omit the URL and response body.

Each decision exposes all eligible functions within the current budget. [Tool calls](https://openrouter.ai/docs/guides/features/tool-calling) must contain exactly one function. Structured arguments are limited to `assessQuestion` (verdict, reason, tools), `searchWeb` (query), `prepareDebate` (thesis, antithesis), `citeSources` (summary, reason, citations), `issueDecree` (also position and reply) and factual web `withhold` (reason). The decree tool preserves the existing `citeSources` journal action. Other calls require an empty object. The adapter rejects truncated output, unexpected actions, malformed usage, nonzero charges and oversized responses. Application independently checks transitions. The operator still selects the case. The planner selects its investigative actions.

A standard connected case allows 16,384 tokens and reserves 4,096 per attempt. The request is capped at 3,072 UTF-8 bytes, with 256 output tokens and a 64 KiB response limit. Input bytes are a conservative size check, not an exact provider token count. Successful calls settle against reported total tokens. A failed or ambiguous response retains the reservation. The same model is never retried automatically for a failed decision.

Both the editorial desk and the planner request disabled reasoning for Nemotron 3.5 to preserve output space for the mandatory tool call. Text sampling follows the published recommendations for [Lightning](https://huggingface.co/nvidia/NVIDIA-Nemotron-3.5-Lightning-30B-A3B-BF16) and [Super VL](https://huggingface.co/nvidia/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-BF16) with temperature 1.0 and top-p 0.95. Other model families receive no reasoning or sampling override. A length stop is recorded as `outputLimitReached`. The adapter discards any partial tool call, checks the reported cost and usage, and permits only the existing budgeted fallback path.

The adapter requires a free model variant and sets [provider routing](https://openrouter.ai/docs/guides/routing/provider-selection) maximum prompt, completion and request prices to zero. Provider fallback is disabled. The request timeout is bounded by the remaining execution window and the per-call limit. A pricing mismatch stops the case. These controls do not limit separate Sprite infrastructure charges.

An optional ordered list of up to two other free models applies to both editorial selection and investigation. Each switch reserves a fresh attempt against the same limits. A transient gateway failure, an unavailable model or a malformed tool call can advance the list. Authentication, billing, cancellation and storage failures stop execution. The selected replacement stays active for the rest of the invocation. On a later wake the primary is tried first, with the original journal and remaining budget. No search is repeated by this policy.

### Adaptive web research

For `investigate`, both the launcher and the executable require an explicit `--tavily` flag. The launcher resolves `sprite-env connectors find tavily` only with `--tavily` and passes the discovery document as `MUA_TAVILY_DISCOVERY`. Use the [Sprites gateway](https://docs.fly.io/sprites/sprites-2/connectors) with the Tavily API key connector. Restrict access to the intended Sprite, `GET /usage` and `POST /search`. The shared transport rejects redirects, caps responses at 64 KiB and omits provider payloads from errors. The [search adapter](https://docs.tavily.com/documentation/api-reference/endpoint/search) posts only to the discovered gateway's `/search` path. It selects basic depth, up to two results, no generated answer and a timeout of at most 15 seconds.

Application allows a web mission only after explicit opt-in and admission. Each search consumes two journal entries. A committed reservation precedes the HTTP request. A second checkpoint retains the outcome. If the process loses a response, the next invocation records the uncertainty and never automatically repeats the request. Normalized duplicate queries are rejected. Up to 52 journal entries allow intake, 25 basic searches and a terminal decision. A new ballot adds one entry for the opposing briefs.

The model sees untrusted excerpts with stable one-based IDs and source hosts. The application never follows result links. It deduplicates URLs and validates every supplied citation reference. Factual cases require recorded evidence for a provisional conclusion. Ballot disputes permit a discretionary decree even after an empty search. The raw provider response stays out of storage and manual investigations stay private.

After the first independent search, the planner prefers to close research and prepare any outstanding briefs. A follow-up is optional. If it adds no new URL or closely repeats an earlier independent search, the worker keeps the receipt and proceeds to deliberation without checking the search quota again or offering abstention. It derives this decision from the journal on every wake. Screening receipts do not count as independent searches. Factual investigations and historical replay are unaffected.

A close repeat shares at least six normalized terms covering at least three quarters of each query. A change in numeric terms exempts a query from this similarity check. The worker applies it only after reading the results. The stricter duplicate check below runs before dispatch. Both checks skip queries with directional terms or explicit negations because word order can change their meaning.

Once a ballot debate can reach a ruling, the live worker also rejects searches with the same set of four or more terms after limited English plural and article normalization. This heuristic leaves historical replay unchanged. On a duplicate, the worker records the blocked step before switching models. Fallbacks can only decide the case, even if a later draft fails validation. The next wake can recover after the diagnostic log rotates. Older cases can still use a matching terminal incident for the exact pending step. After an independent search attempt, even an empty result permits a final ballot decree. Factual cases still need fresh evidence for duplicate recovery. This review needs no Tavily connection. The marker adds no search, debit or journal step and expires on the next accepted checkpoint.

### Shared research budget

The [Tavily usage endpoint](https://docs.tavily.com/documentation/api-reference/endpoint/usage) supplies account consumption and key limits before each eligible search decision. Each [basic search](https://docs.tavily.com/documentation/api-credits) costs one credit. The case journal limits lifetime reservations to 25, including uncertain attempts. A failed quota read stops before any new model call or search reservation.

The UTC monthly ledger uses the lower of the plan limit and 1,000 credits. Deduct a 10% reserve rounded up and reported usage. Apply any tighter key balance. Reconcile by taking the lower of that result and the remaining local balance. A delayed provider reading cannot restore an already reserved credit. This assumes one shared database and one stable provider account. The ledger cannot coordinate with external consumers.

The shared daily remainder is `max(0, floor((balance + spentToday) / daysLeftIncludingToday) - spentToday)`. For a fresh 1,000-credit plan in a 31-day month this gives 29 shared credits on day one. One investigation may use up to 25. Unspent capacity remains in the balance. A new search requires enough case tokens and model calls for the search decision and all remaining stages, including both briefs and ruling for a new ballot. The planner sees the minimum of case, daily, tool and step capacity. A factual inquiry without evidence pauses if the daily budget is depleted. A ministerial debate can rule on the arguments alone.

The SQLite transaction that appends a query also rechecks and debits the shared ledger. Concurrent workers may observe the same estimate, but only one can reserve the last credit. No network call runs inside a transaction. The migration adds `research_budgets` without changing prior cases. Back up the database before upgrading. A rollback drops this table, so restore the matching ledger before resuming research in the same month.

Session editions release model capacity cumulatively in 96 shares per UTC day and search capacity in 24 hourly shares. The ledger subtracts actual reservations from the released total. The first quarter releases 10 model calls, the first half hour 20 in total and the final quarter the full 1,000. A search is offered only while at least two model attempts remain available. Other commands share the same daily counters. Unused model capacity expires at midnight UTC.

All metered planner attempts share a local ceiling of 1,000 per UTC day. Check the applicable [OpenRouter free model limit](https://openrouter.ai/docs/api_reference/limits) before enabling the worker. Upstream rate limits still apply. Only web-enabled cases allow 27 full reservations of 16,384 tokens each (442,368 total). Actual token usage settles after successful calls. Web requests are bounded to 14,080 bytes and 1,536 output tokens.

Whenever search is offered, the planner sees every query checked by the duplicate guard, including any inconclusive screening query. The adapter preserves all source IDs and finds the largest common excerpt limit that fits the encoded request, cutting only at Unicode scalar boundaries. If the history still cannot fit, it prepares a final review locally using only already eligible decisions. It validates the response against that narrower set of tools. This requires no additional provider call.

## Office of Public Communications

The Official Gazette selects published rulings for one LinkedIn Page. Only a new ruling with a configured channel creates a candidate in `public_communications`, in the same transaction as the decree. Its key is the publication ID prefixed with `decree-`. Opening a ballot no longer creates a notice. The `CreateGazetteEditions` migration expires pending legacy notices and keeps existing receipts and uncertain reservations.

`Scripts/daily-cycle` runs communications separately and preserves the core command’s exit status. The first edition runs between 08:00 and 16:00 UTC. The optional second runs from 16:00 until midnight. Both close at the end of their window, including after a missed wake. No public route can commission a selection.

`FluentGazetteStore` reserves one edition and one free model call in a single SQLite transaction. It leaves two released calls available for casework. An empty list or insufficient allowance leaves the slot available for a later wake. The editor sees only IDs, questions and rulings for up to 12 recent candidates from the last 24 hours. Its sole tool accepts an offered ID or `pass`. Swift supplies the exact public text, reference and canonical link. No search, accounting summary or model-written copy enters the post.

A unique UTC start in `gazette_editions` prevents a second call after a pass, malformed response or interruption. A completed edition with no publication ID records a pass. A selected ID is unique across editions. The selection makes one candidate pending until the earlier of its original expiry and the end of the window. Delivery retries need no new inference. Unselected candidates expire after 24 hours. Back up SQLite before upgrading and restore the matching database when rolling back.

The additive `AddCommunicationDelivery` migration leaves existing publication grants empty. Each new event records the configured channel and its maximum delivery mode. The worker also requires public mode and a matching channel at delivery. A channel mismatch defers delivery. Without a grant or with publication switched off, the worker can only create drafts. The reservation transaction rechecks the current window, selected decree, channel, delivery mode and expiry. Reducing the limit to one edition blocks afternoon retries on the next invocation. The manual `draft-communications` command always saves drafts.

`BufferDestination` verifies the exact LinkedIn Page through the Sprite gateway. Before a public submission, `PublicRecordCheck` requests the linked page without credentials or redirects and requires HTTP 200 with the expected canonical URL. Failed read checks back off for five minutes, thirty minutes, then three hours.

After reservation, the worker sends one of two fixed GraphQL mutations outside SQLite, binding text and channel as variables. Drafts require `saveToDraft: true`, a draft status and no delivery timestamps. Public submissions require automatic `shareNow` delivery and an accepted status. Both paths require a matching channel, a valid post ID and no GraphQL errors. The private ledger distinguishes drafts from submissions. Final delivery remains visible in Buffer. An uncertain result requires manual review to avoid duplicates.
