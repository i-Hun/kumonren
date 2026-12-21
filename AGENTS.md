# AGENTS.md — Kumoren

Entry point for any coding agent working in this repository. Keep it short; details live in
the documents it points to.

## Layout

- `docs/spec/` — the 19-chapter specification. Canon for what the product is.
- `docs/adr/` — decision records (read the README and the relevant numbered ADRs).
- `docs/architecture.md` (+ `architecture.html`) — planes, trust zones, flows.
- `docs/ENGINEERING.md`, `docs/SCHEMA.md`, `docs/STACK.md`, `docs/DESIGN.md` — canon per
  engineering area: built and machine-checked facts, the `prototypes/delegation-handoff/` data schema, pinned
  stack, UI design decisions. They cite the spec and ADRs; they do not replace them.
- `prototypes/delegation-handoff/` — a synthetic, runnable Gleam/OTP + PostgreSQL slice of one delegation scenario.
  It is not production code; it demonstrates the Exchange boundary, private Planner, WIP slot
  and recovery rules.

## Commands

There is no local Gleam toolchain assumed: everything runs in a pinned Docker image via `run.sh`.

```sh
./prototypes/delegation-handoff/run.sh test   # format check, deps, build, PostgreSQL, gleam test
./prototypes/delegation-handoff/run.sh demo   # A -> Exchange -> B scenario, prints PASS/FAIL lines
```

Inside the container the same steps are `gleam format --check src test`, `gleam deps download`,
`gleam build`, `gleam test`. A change is done only when `./prototypes/delegation-handoff/run.sh test` is green.

## Rules that the compiler does not enforce

- **Canon first.** `docs/spec/` and accepted ADRs are the source of truth. If code and spec
  disagree, fix the code or raise the conflict in the card; do not silently redesign.
- **Errors are domain types.** Name error variants explicitly (no string errors); an `Error` is
  returned to the caller or mapped deliberately, never swallowed by a default value.
- **No `let assert` in `src/`.** Pattern matches use `case`; `let assert`, `todo`, `panic` are
  acceptable only in tests and demo entry points.
- **Packages first, Gleam not Erlang.** Use mature Hex packages (`pog`, `wisp`/`mist`,
  `gleam_otp`, `gleam_erlang`, `gleam_crypto`, `gleam_json`, ...) instead of reimplementing them
  (ADR-0002). Adding the package the task needs is part of that task. Check its API and version
  in Hex; do not invent functions from memory — confirm from the manifest, the package source or
  the docs. A hand-written `*_ffi.erl` is allowed only when no package exists, stays small and
  starts with a comment saying why. `manifest.toml` pins what is actually built.
- **One codebase.** A new slice extends the existing code; never copy a previous slice into a
  new directory.
- **SQL is append-only.** `prototypes/delegation-handoff/schema.sql` shows the durable state machine; existing
  statements and constraints are never rewritten in place without a card that says so.
- **Tests go red.** Every new behaviour gets an assertion at a public surface. Where a test
  guards a refusal or a race, prove it can fail (mutation run) and record the failure count.
- **Target is `erlang`.** Do not mix JavaScript FFI or other targets into `prototypes/delegation-handoff/`.
- **Commit author is Oleg Nagornyy.** Never set an agent identity in git author/committer.
- **Scope.** Touch only the files named in the card; leave `docs/spec/` untouched unless the
  card is explicitly about the specification.
