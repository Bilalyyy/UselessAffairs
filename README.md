# Ministry of Useless Affairs

*Solving problems nobody has.*

A fictional institution created for satire. The current Swift application serves a read-only register of the 20 most recently published decrees at `/`. A new database has no entries. Investigation and publication workflows are not yet implemented.

## Local development

Use Swift 6.3 or later. Run these commands from the package root so Vapor can locate the templates, assets and database.

```sh
swift build
swift run UselessAffairs migrate --yes
swift run UselessAffairs serve
```

Open [the register](http://127.0.0.1:8080/). Apply pending migrations before starting the server after a schema change. Local state lives in `runtime/data/ministry.sqlite`. The application leaves the Vapor starter database untouched.

Run `swift test` to exercise the register against isolated SQLite databases. Tests require no external services or credentials.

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
