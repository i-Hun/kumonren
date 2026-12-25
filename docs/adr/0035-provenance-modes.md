# ADR-0035: Provenance modes for every component

Status: superseded 2026-12-23. Accepted 2026-12-20, closed review B15. Its table went with the specification draft. A pull request says why it takes a new package ([ADR-0044](0044-gleam-core-elixir-packages.md)), [References](../REFERENCES.md) lists projects and components, and the licences we may ship are in [ADR-0021](0021-fully-open-source.md).

## Context
A fully open product ([ADR-0021](0021-fully-open-source.md)) needs a licence and upgrade owner per part.

## Decision
- Each building block is **adopt**, **adopt+extend** (plus an **own** row), **idea** or **own**.
- Each chapter names a block's provenance once: `Name — mode — URL` (or `Name — own — <defining spec chapter>`).
- Table: [chapter 3](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/03-components.md#32-full-provenance-table).
- Disallowed licences appear only as **idea**; Kumonren Engine is **own**.

## Consequences
- A new dependency without a row fails review.
