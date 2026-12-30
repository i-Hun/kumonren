# Contributing

Use English for issues, code, comments and docs. Discuss the work, not the person.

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
5. Run the relevant [local checks](AGENTS.md#commands). See also the [opt-in real-service scenario](docs/guide/live-integrations.md).
6. Open the pull request and fill in its template. A maintainer reviews the exact commit, builds it together with `main` and merges it.

Ask first before you change `.github/`, the rules in `scripts/` or an applied migration. By contributing you agree that your work is under the [Apache License 2.0](LICENSE).

## Public history checks

Push to your fork under your own identity. Maintainers apply accepted changes to a checked branch. The [history workflow](.github/workflows/public-history.yml) checks incoming commits.

Maintainers run `scripts/checked-push.sh` from the root. Both `origin` URLs must be `https://github.com/i-Hun/kumonren` (optional `.git`), without redirects. The wrapper refuses updates to `main`, force pushes and deletions. Checked commits require the name `Oleg Nagornyy` with `nagornyy.o@gmail.com` or `i.hun@ya.ru` as author and committer, with one exception: a two-parent merge with the exact committer `GitHub <noreply@github.com>` requires either author email but allows any author display name. This checks metadata, not signatures or authenticity. The bans on AI attribution and reserved private paths still apply.

Verify the initial public commit independently. Replace the placeholder with its full lowercase SHA:

```sh
git config --local kumonren.publicRoot '<verified-public-root>'
```

Never infer the pin from the destination. Fetched `origin/main` must have that single root and be an ancestor of the outgoing commit.

Start public history with one new root detached from private history. Before publishing, review all content and scan every commit with `python3 scripts/check_public_history.py --full-history --head <exact-SHA>`. Later CI scans incoming commits. The scanner checks paths and metadata, not file contents.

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
