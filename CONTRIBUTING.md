# Contributing

Thank you for helping. Everything in the project is in English: issues, code, comments and documents. Be kind, and discuss the work, not the person.

## Ask or report

- A question or an idea to talk over: [Discussions](https://github.com/i-Hun/kumonren/discussions).
- A bug or a feature: [open an issue](https://github.com/i-Hun/kumonren/issues/new/choose) and fill in the form.
- A vulnerability: [privately](SECURITY.md), never in an issue.

The repository is public. Remove keys, personal data and anything internal to your company from what you post.

## Propose a change

1. For anything larger than a fix, agree on an issue first.
2. Fork the repository and branch from `main`. One pull request does one thing.
3. Read [Code](docs/CODE.md) before writing code, [DESIGN.md](DESIGN.md) before changing the web UI. Coding agents also follow [AGENTS.md](AGENTS.md).
4. Add a test that fails without your change.
5. Run the checks of what you changed, listed in [AGENTS.md](AGENTS.md#commands).
6. Open the pull request and fill in its template. A maintainer reviews the exact commit, builds it together with `main` and merges it.

Ask first before you change `.github/`, the rules in `scripts/` or an applied migration. By contributing you agree that your work is under the [Apache License 2.0](LICENSE).

## Public history checks

Push to your own fork under your own identity. Maintainers apply accepted changes on a checked branch before landing; the [history workflow](.github/workflows/public-history.yml) checks incoming commits against the repository policy.

Authorized writers use `scripts/checked-push.sh` from the root. Both `origin` URLs must be `https://github.com/i-Hun/kumonren` (optional `.git`); redirects are refused. The wrapper will not push `main`, force updates or delete branches. Every outgoing commit must name `Oleg Nagornyy <nagornyy.o@gmail.com>` as author and committer, omit AI attribution and exclude reserved private paths.

Authorized writers: independently verify the initial public commit supplied at cutover. Set `verified_public_root` to its 40-character lowercase SHA and pin it in each clone:

```sh
git config --local kumonren.publicRoot "$verified_public_root"
```

Never infer the pin from the destination. The wrapper requires fetched `origin/main` to have exactly that root and be an ancestor of the outgoing commit.

For initial publication, create a new root, review the entire snapshot and run `python3 scripts/check_public_history.py --full-history --head <exact-SHA>` before the first push. The scan checks paths and commit metadata, not secrets or content. CI checks pushes and pull requests after publication; it cannot undo exposure.

## Set up

Review [mise.toml](mise.toml) and [mise.lock](mise.lock) first (`-y` accepts trust). Install Erlang/OTP, Elixir, Gleam, Node.js and pnpm with [mise](https://mise.jdx.dev/) 2026.12.19:

```sh
mise install -y
```

Refresh the Ubuntu 24.04/26.04 x64 pins with `mise lock --platform linux-x64`.

You still need rebar3, Python 3.11+, a disposable PostgreSQL 18 and `psql`. End-to-end tests also need Docker with Compose.

```sh
export DATABASE_URL=postgres://postgres:postgres@127.0.0.1:5432/postgres
scripts/migrate.sh
(cd packages/sessions && mise exec -- gleam test)
python3 scripts/check_code.py
```

The [legacy checksum manifest](migrations/legacy-checksums) keeps upgrades and rollbacks compatible after a one-time comment cleanup. Only an exact filename and cleaned SHA-256 match uses the original checksum, including on fresh installs. All other files use their raw SHA-256. Add a new file to change an applied migration.
