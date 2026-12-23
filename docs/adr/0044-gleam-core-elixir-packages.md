# ADR-0044: A Gleam core, packages in Elixir are welcome

Status: accepted when its pull request is merged. Supersedes the ban on Elixir and the choice of the job queue in [ADR-0040](0040-one-repository-gleam-only.md).

## Context
ADR-0040 said "Gleam only" and gave up Oban and Ecto for that reason. The owner never meant a ban: the core is written in Gleam, packages from Elixir are fine, and code of our own is fine where it pays. The danger that ADR-0040 saw is still real. The last prototype was 58 % Erlang, because agents wrote logic in it.

## Decision
- Our logic is Gleam: rules, decisions, state changes, HTTP.
- Any maintained Hex package may be used, in Gleam, Erlang or Elixir.
- A bridge to such a package lives in `packages/ffi`, as `@external` functions and Elixir files. It starts, calls and converts, and it returns typed values.
- All Elixir files together stay under 300 lines. The limit is in `scripts/code_rules.toml` and CI checks it. More than that means logic has moved there.
- No Erlang files of our own. One bridge language is enough.
- CI and the build image carry Elixir, so a package that needs it builds without a change there. The running image needs nothing, because Gleam ships the Elixir libraries with the application.

## Alternatives
- **Keep the ban.** One language, but we would write what others have already made reliable.
- **Allow Elixir everywhere.** No limits to explain, but agents would again write logic where the compiler does not see a missed case.

## Consequences
- Ready packages against our own code is a question of cost in each case. The job queue was the first one: [ADR-0043](0043-job-queue-in-postgres.md) takes Oban.
- An optional requirement of an Elixir package must be named in our `gleam.toml`, for example `postgrex` for `ecto_sql`.
