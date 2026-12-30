# Engineering and review standards

Each feature should make its entry points, business rules, dependencies and tests easy to find.

## One feature, three layers

Organize code by business capability under `Sources/UselessAffairs/Features/`. Create the following example components only as needed.

```text
Features/Investigations/
  Controller/
    Views/
      InvestigationViewController.swift
      InvestigationViewModel.swift
    Actions/
      InvestigationActionController.swift
    CLI/
      InvestigateCommand.swift
  Application/
    ReadInvestigation.swift
    ResumeInvestigation.swift
    Domain/EligibilityRule.swift
    Ports/InvestigationStore.swift
  Data/
    FluentInvestigationStore.swift
    InvestigationRecord.swift
    Migrations/CreateInvestigations.swift
```

| Layer | Responsibility | Boundary |
| --- | --- | --- |
| Controller | HTTP and CLI input adapters decode requests, validate their shape, invoke a use case and translate the result into a Leaf view, HTTP response or CLI output. | No business calculations, Fluent access or direct model calls. |
| Application | Use cases, domain types, invariants, decision policies and outbound ports. The domain belongs inside this layer. | Keep Swift code independent of Vapor, Leaf, Fluent, SQLite and external providers. |
| Data | Outbound adapters for Fluent, files, remote sources and model calls. Translate external formats and technical failures. | Keep Fluent records, provider responses and SQL details private to this layer. |

**Dependency direction** — `Controller → Application ← Data`. Vapor startup wires concrete adapters through constructor injection. Only this composition root knows the concrete implementations on both sides. Use cases must never reach into a global container.

For example, the CLI calls `ResumeInvestigation`. The use case validates the transition and asks `InvestigationStore` to save a revision if the version still matches. The Fluent adapter performs the atomic write. A conflict becomes an explicit domain outcome. The view controller receives only `ReadInvestigation`, so it cannot run an investigation.

Mirror this layout under `Tests/UselessAffairsTests/Features/`. Features interact through Application contracts. Extract shared code when a stable common need emerges. Folders within a single Swift target cannot enforce isolation. Review imports and signatures.

## Frontend and backend

Leaf renders on the server within the same Vapor project. Directory boundaries and presentation contracts separate frontend and backend concerns.

| Location | Contents |
| --- | --- |
| `Resources/Views/Investigations/` | Feature templates. Keep common layouts and components in `Resources/Views/Shared/`. |
| `Resources/Assets/Investigations/` | Feature CSS and JavaScript sources, as needed. |
| `Public/assets/` | Browser-ready files only, including compiled CSS. |
| `Sources/UselessAffairs/Features/Investigations/` | Swift backend, including HTTP and CLI adapters. |

Expose only displayable fields through dedicated view models. Templates handle layout, loops and presentation conditions. The backend enforces eligibility, permissions and state transitions even when the interface hides an action.

### Separate controllers

- **Views** — a `…ViewController` handles GET requests, calls read-only use cases, builds a view model and renders Leaf. It cannot mutate case state or trigger the agent.
- **Actions** — an `…ActionController` verifies authorization and request validity before invoking a command. Use POST, PUT, PATCH or DELETE for mutations. Return a status, JSON DTO or 303 redirect to a read route after a form submission. Never render Leaf. Protect cookie-authenticated mutations against cross-site request forgery.
- **CLI** — commands invoke use cases directly without depending on HTTP controllers.

Register view and action routes separately. Controllers never call one another. Ballot submission is the sole public action. Only the CLI can launch investigations.

Verify that loading or refreshing a page leaves cases unchanged and never contacts the model. Test rejection of public mutations. When an action becomes available, test its permissions, response and independent retrieval of the result.

## SOLID in practice

- **Single responsibility.** Separate orchestration, eligibility, calculation and presentation so each can evolve independently.
- **Open/closed.** When a second rule emerges, isolate what varies. Adding a rule should leave routes and storage alone unless the domain requires a change.
- **Liskov substitution.** Document port guarantees for missing records, conflicts and idempotency. Run the same contract tests against test doubles and real adapters where those guarantees matter.
- **Interface segregation.** Give each consumer only the operations it needs. Avoid universal CRUD repositories.
- **Dependency inversion.** Define ports around use case needs. Inject external effects, including time when it affects decisions. Keep pure calculations simple without introducing a protocol for each one.

## Swift and persistence

- Prefer immutable value types, explicit identifiers and enums for state. Limit visibility. Use consistent English names.
- Preserve useful comments and update them as behavior changes. Add comments in English wherever they clarify intent, constraints, trade-offs or operational consequences in code and configuration. Avoid restating what the code already makes clear.
- Use structured concurrency, propagate cancellation and errors, and respect Sendable. Keep blocking work off NIO event loops. Justify any concurrency check bypass in review. Avoid force unwraps and silently discarded errors in runtime paths.
- **Use Fluent by default.** Document concrete exceptions in the repository, such as an atomic operation Fluent cannot express or a measured performance gain. Record the limitation, alternative, benefit and regression test. Keep SQL in Data, bind values and allow only approved dynamic identifiers.
- Version migrations. Test fresh databases and upgrades from the previous version. Define rollback or restore procedures. Bound reads, paginate lists, review indexes and avoid N+1 queries. Keep network calls outside transactions.

## Security from the first commit

- **Repository and CI.** Review staged changes and new files before each commit. Scan changes and history before release with a tool that masks findings. Git ignore rules do not protect tracked files. Use dummy examples. Keep databases, backups, traces, sensitive screenshots and private data out of commits, images and artifacts. Revoke or rotate leaked secrets immediately, then address exposure and history.
- **Dependencies.** Track Package.resolved. Review transitive changes, licenses and security advisories. Minimize CI permissions, pin external actions to immutable revisions and isolate untrusted contributions from release secrets.
- **HTTP.** Keep public routes read-only except for ballot submission and the two fixed citizen motions on published decrees. A filing may reserve a hearing. Only a scheduled worker may invoke the model. Limit input size, pagination, request rate and processing time. Escape values for their output context, including model text. Validate links, reject untrusted raw HTML and verify production security headers. Serve only intended public assets.
- **Agent.** Treat appeals, CSV files, remote responses and model output as untrusted. Check each tool against state, schema, arguments and budget. Never let the model supply shell commands, SQL, arbitrary paths or arbitrary URLs. Resolve source IDs to approved HTTPS destinations, validate redirects and cap response size and duration. Reject unknown actions. See [OWASP guidance on prompt injection](https://cheatsheetseries.owasp.org/cheatsheets/LLM_Prompt_Injection_Prevention_Cheat_Sheet.html).
- **Operations.** Grant connectors the minimum permissions required. Separate technical logs from public history. Publish only explicitly approved fields. Never expose tokens, sensitive headers, internal prompts, raw provider responses or stack traces. Correlate incidents by case and action ID.

## Verification

- [ ] Keep the diff focused. Verify layer boundaries and justify exceptions.
- [ ] Cover success, edge cases and failures with deterministic tests. Include a reproducer for each bug fix.
- [ ] Where applicable, test isolated real SQLite databases, migrations, conflicts, recovery, Vapor routes, escaped output and unauthorized actions. The default suite needs no keys, external network or paid services.
- [ ] Run `swift build` and `swift test`. Resolve new project warnings.
- [ ] Review security, privacy, accessibility, cost and performance. Document how to reproduce the behavior with public or synthetic data.
