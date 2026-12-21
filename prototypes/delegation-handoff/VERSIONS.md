# VERSIONS — фактический стек handoff против реестров

Проверка: 2026-12-21 02:00–03:05 UTC (05:00–06:05 МСК), карточка t_d042fec5.
Обновлено 2026-12-21 02:55 UTC (05:55 МСК), карточка t_d6ddfcb0 — OTP 29 и пины версий в `run.sh`.
`prototypes/delegation-handoff/manifest.toml` и `prototypes/delegation-handoff/gleam.toml` в ходе проверки не менялись.

## Пакеты (факт = manifest.toml, это же скачано в build/packages)

| пакет | в manifest | latest (hex.pm) | отставание | источник |
|---|---|---|---|---|
| gleam_stdlib | 1.3.2 | 1.3.2 (`latest_version`/`latest_stable_version`) | 0 (актуально) | https://hex.pm/api/packages/gleam_stdlib (updated_at 2026-12-12) |
| gleeunit | 1.11.0 | 1.11.0 (`latest_version`/`latest_stable_version`) | 0 (актуально) | https://hex.pm/api/packages/gleeunit (updated_at 2026-06-07) |

- Транзитивных пакетов в `manifest.toml` нет: `gleeunit` требует только `gleam_stdlib`, обе записи — в корне `packages`.
- `gleam_stdlib 1.3.2` требует `gleam >= 1.14.0`; в контейнере `gleam 1.19.2` — требование выполнено.
- `security_advisories` у обоих пакетов в hex.pm API пусты. CVE/транзитивные зависимости — **не проверено** (вне объёма карточки).

## Инструменты окружения (контейнер `./prototypes/delegation-handoff/run.sh`)

База: `erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b` (Docker Hub, тег обновлён 2026-12-18; внутри Alpine 3.25.1, репы v3.25 main+community).

| компонент | в контейнере (факт) | latest upstream | отставание | как запинен | источник |
|---|---|---|---|---|---|
| Erlang/OTP | 29.2 (erts 17.1.3): `/usr/local/lib/erlang/releases/29/OTP_VERSION` = `29.2`, `erl ... otp_release` = **29** | OTP-29.2 (2026-12-09) | 0 (актуально) | база образа по digest | github.com/erlang/otp releases; образ |
| Gleam | 1.19.2 (`gleam --version`) | v1.19.2 (2026-10-12) | 0 (актуально) | `GLEAM_VERSION` в `run.sh` + sha256 бинарника по арх (`x86_64` `2ba2afb6…f41f`, `aarch64` `d1d1a9d5…d4f1`); несовпадение — `sha256sum -c` падает | github.com/gleam-lang/gleam releases `v1.19.2` |
| rebar3 | 3.27.0 (`/usr/local/bin/rebar3`, уже в образе: `rebar 3.27.0 on Erlang/OTP 29 Erts 17.1.3`) | — (нужен только сборке) | не сверял | в образе по digest, apk не ставится | образ |
| PostgreSQL | 19.0 (`psql (PostgreSQL) 19.0`, `initdb (PostgreSQL) 19.0`); пакеты `postgresql19=19.0-r1`, `postgresql19-client=19.0-r1` | — | не сверял | `apk add pkg=ver` из main v3.25 | apk policy в контейнере |

- Прежняя база (Alpine 3.25.0 `alpine@sha256:694479…f78bc`) давала OTP 28.5.0.10: `apk add erlang` ставил `erlang28-28.5.0.10-r0`. В репах v3.25 пакета `erlang29` нет, OTP 29.2 приходит только с образом `erlang:29.2-alpine`.
- Полный перечень пинов в `run.sh`: база по digest; Gleam — версия + sha256 tarball из GitHub-релиза; `rebar3` и `erlang`/`erlang-dev` apk не ставит (OTP 29.2 и rebar3 3.27.0 уже в образе); PostgreSQL — `postgresql19=19.0-r1 postgresql19-client=19.0-r1`.
- Транзитивные зависимости PostgreSQL не запинены (идут из той же репы v3.25 по индексу): `postgresql-common-1.4-r1`, `libpq-19.0-r1`, `readline-8.3.3-r1`, `lz4-libs-1.10.0-r1`, `zstd-libs-1.6.0-r1`, `tzdata-2026f-r0`, `icu-data-en-78.3-r0`, `icu-libs-78.3-r0`, `gdbm-1.26-r0`, `libsasl-2.1.28-r9`, `libldap-2.6.15-r0`, `numactl-2.0.19-r0`, `liburing-2.15-r0`, `xz-libs-5.8.5-r0`, `libxml2-2.13.9-r5`.
- Alpine 3.26 на 21.12 не выпущен (в dl-cdn.alpinelinux.org/alpine и alpinelinux.org/releases нет v3.26) — сравнивать не с чем.
- OTP 29.2 добавляет 14 предупреждений компилятора Erlang (`'catch ...' is deprecated`, советуют `nowarn_deprecated_catch`): `db_ffi.erl` — 9, `process_ffi.erl` — 3, `runtime_ffi.erl` — 2. На OTP 28 предупреждений 0. Сборка и тесты на них зелёные; правка `.erl` — вне объёма карточки t_d6ddfcb0.

## target erlang vs js

- `gleam.toml`: `target = "erlang"`; JavaScript-таргета в проекте нет (`build/dev/` содержит только `erlang`).
- `gleam_stdlib` — сдвоенный пакет (erlang + js модули); при `target = "erlang"` собираются только BEAM-модули, JS/Node-зависимости в слайсе не участвуют, `gleeunit` работает через EUnit на Erlang.
- Отдельной строки про Node.js/JS-версии поэтому нет: окружение целиком BEAM.

## Вывод

1. **Пакеты (gleam_stdlib, gleeunit): bump не нужен** — фактические версии из `manifest.toml` совпадают с `latest_stable_version` в hex.pm; диапазоны `>= 1.0.0 and < 2.0.0` в `gleam.toml` дрейфа не создали.
2. **Gleam: bump не нужен** — в контейнере ровно последний релиз v1.19.2, теперь он ещё и запинен по версии и sha256.
3. **Erlang/OTP: сделано (t_d6ddfcb0)** — база `erlang:29.2-alpine` по digest, OTP 29.2 (`otp_release` = 29). Было 28.5.0.10 (Alpine 3.25): `./prototypes/delegation-handoff/run.sh test` до и после — 37 passed, `demo` PASS на OTP 29. На OTP 29 появились 14 предупреждений `'catch ...' is deprecated` в FFI `.erl` (не падения); их правка — отдельной карточкой, если решим.
4. **Пины apk: сделано (t_d6ddfcb0)** — `run.sh` больше не ставит незапиненные версии: база по digest, Gleam — версия + sha256 tarball из GitHub-релиза, PostgreSQL — `postgresql19=19.0-r1 postgresql19-client=19.0-r1`; `erlang`/`erlang-dev`/`rebar3` из apk не ставятся (уже в образе). Не запинены только транзитивные зависимости PostgreSQL (список выше) — если понадобится и они, это отдельная карточка про свой образ.
5. CVE и транзитивные зависимости hex-пакетов — не проверялись (вне объёма).
