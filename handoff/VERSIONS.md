# VERSIONS — фактический стек handoff против реестров

Проверка: 2026-12-21 02:00–03:05 UTC (05:00–06:05 МСК), карточка t_d042fec5.
`handoff/manifest.toml` и `handoff/gleam.toml` в ходе проверки не менялись.

## Пакеты (факт = manifest.toml, это же скачано в build/packages)

| пакет | в manifest | latest (hex.pm) | отставание | источник |
|---|---|---|---|---|
| gleam_stdlib | 1.3.2 | 1.3.2 (`latest_version`/`latest_stable_version`) | 0 (актуально) | https://hex.pm/api/packages/gleam_stdlib (updated_at 2026-12-12) |
| gleeunit | 1.11.0 | 1.11.0 (`latest_version`/`latest_stable_version`) | 0 (актуально) | https://hex.pm/api/packages/gleeunit (updated_at 2026-06-07) |

- Транзитивных пакетов в `manifest.toml` нет: `gleeunit` требует только `gleam_stdlib`, обе записи — в корне `packages`.
- `gleam_stdlib 1.3.2` требует `gleam >= 1.14.0`; в контейнере `gleam 1.19.2` — требование выполнено.
- `security_advisories` у обоих пакетов в hex.pm API пусты. CVE/транзитивные зависимости — **не проверено** (вне объёма карточки).

## Инструменты окружения (контейнер `./handoff/run.sh`, alpine@sha256:694479…f78bc = Alpine 3.25.0, репы v3.25 main+community)

| компонент | в контейнере (факт) | latest upstream | отставание | источник |
|---|---|---|---|---|
| Gleam | 1.19.2 (`gleam --version`, apk `gleam-1.19.2-r1`) | v1.19.2 (2026-10-12) | 0 (актуально) | github.com/gleam-lang/gleam releases/latest; apk policy в контейнере |
| Erlang/OTP | OTP 28 → `erl ... otp_release` = **28**, пакет `erlang28-28.5.0.10-r0` | OTP-29.2 (2026-12-09); OTP 28-ветка: 28.5.0.10 (2026-12-09) | major: 1 (28 vs 29); patch: 0 в ветке 28 | github.com/erlang/otp releases; apk info/policy в контейнере |
| rebar3 | 3.28.1 | — (нужен только сборке) | не сверял | `apk info -v` |

- В репах Alpine 3.25 (`community`) есть только `erlang27` и `erlang28` — `erlang29` пакета нет, поэтому `apk add erlang` физически даёт 28.5.0.10 (последний патч ветки 28). ОТP 29.2 доступен только переходом на другую базу (Alpine edge/3.26+) или сборкой из исходников.
- `apk add` в `run.sh` версии не пиннит: образ запинован по digest, но `apk update` тянет текущий индекс v3.25 — внутри одной ветки пакет может смениться на патч. Фактические версии на момент проверки зафиксированы выше.

## target erlang vs js

- `gleam.toml`: `target = "erlang"`; JavaScript-таргета в проекте нет (`build/dev/` содержит только `erlang`).
- `gleam_stdlib` — сдвоенный пакет (erlang + js модули); при `target = "erlang"` собираются только BEAM-модули, JS/Node-зависимости в слайсе не участвуют, `gleeunit` работает через EUnit на Erlang.
- Отдельной строки про Node.js/JS-версии поэтому нет: окружение целиком BEAM.

## Вывод

1. **Пакеты (gleam_stdlib, gleeunit): bump не нужен** — фактические версии из `manifest.toml` совпадают с `latest_stable_version` в hex.pm; диапазоны `>= 1.0.0 and < 2.0.0` в `gleam.toml` дрейфа не создали.
2. **Gleam: bump не нужен** — в контейнере ровно последний релиз v1.19.2.
3. **Erlang/OTP: отстаёт на major (28 против 29.2)**, но в базе Alpine 3.25 пакета `erlang29` нет; обновление = смена базы образа, а не правка кода. Отдельная карточка `type: deps`, необязательная; если делать — шаги: (a) выбрать базу с erlang29 и перепиновать digest в `run.sh`; (b) `./handoff/run.sh test` до (базлайн 37 passed) и после; (c) сверить `gleam build` warnings и `gleam test` на OTP 29.
4. Отдельным шагом (тоже `type: deps`, по желанию Олега): запинить версии apk (`gleam=…`, `erlang=…`) или вынести сборку в свой образ, чтобы `run.sh` был воспроизводим по версиям, а не только по базе.
5. CVE и транзитивные зависимости пакетов — не проверялись (вне объёма).
