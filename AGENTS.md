# AGENTS.md

Read [docs/CODE.md](docs/CODE.md) before writing code and [DESIGN.md](DESIGN.md) before changing the web UI. Use `packages/sessions/src/sessions/accept_message/` as the sample slice.

## Coding rules

- Application logic is in Gleam. Use maintained Hex packages where they save code. The web UI is TypeScript and shows what the hub decides; it does not decide rights, money or approvals.
- Use `@external` and Elixir files only in `packages/ffi`. Bridges start, call and convert; they return typed values and make no decisions.
- Return typed `Result` errors. No `let assert`, `assert`, `panic`, `todo` or `echo` in `src/`, except the startup panic described in [Code](docs/CODE.md#rules). Do not hide errors behind defaults or add a switch to disable checks.
- Put SQL in `.sql` files, not Gleam strings. Generate query bindings with squirrel. Keep network calls out of database transactions. Do not edit applied migrations.
- Extend existing slices. Name things by what they do. Add ports, tables, settings and packages only with the code that uses them.
- Test behavior through public functions. For a guard or a race, see the test fail with the guard or race protection broken.
- Do not change code checks or CI to make a change pass. Update docs only when a fact changes; link to its existing home rather than duplicating it.

## Commands

Set up the pinned tools and prerequisites in [Contributing](CONTRIBUTING.md#set-up). Run Gleam commands in each changed package. Database-backed tests need `DATABASE_URL` and a PostgreSQL database prepared with `scripts/migrate.sh` from the repository root.

```sh
gleam format src test
gleam build --warnings-as-errors
gleam test
gleam run -m squirrel        # after changes to a package's SQL queries
python3 scripts/check_code.py  # from the repository root
python3 scripts/link_check.py  # from the repository root
```

In `kumonren-ui/`, use the pinned Node.js and pnpm versions:

```sh
pnpm install --frozen-lockfile
pnpm lint && pnpm format:check && pnpm typecheck && pnpm api:check
pnpm test && pnpm build
pnpm api:gen                 # after changing docs/openapi.json
```

For the public site, prepare the generated screenshots in `kumonren-ui/.data/site/screens` before running `pnpm site:build`. The `screens` job in the public [Pages workflow](.github/workflows/pages.yml) shows how to start the scripted model and generate the assets.

The site browser E2E tests need that build, the generated screenshots and Playwright Chromium. From `kumonren-ui`, run:

```sh
pnpm exec playwright install --with-deps chromium
pnpm site:test
```

For `pnpm e2e`, start `deploy/compose/up.sh` first. Company sign-in tests also need OpenSSL and free port 4461; they reuse local images in a separate Compose project. Running with `E2E_BASE_URL` and `E2E_TOKEN` against an existing hub excludes sign-in tests that need their own provider and database.

For maintainer pushes, see [public history checks](CONTRIBUTING.md#public-history-checks).
