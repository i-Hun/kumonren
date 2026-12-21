# ADR-0035: Provenance modes for every component

Status: accepted (20 December 2026). Closes review B15. Post-probe amendment to `5d6d9df`.

## Context
A fully open product ([ADR-0021](0021-fully-open-source.md)) needs a licence and upgrade owner for
every part.

## Decision
- Each building block is **adopt**, **adopt+extend** (plus an **own** row), **idea** or **own**.
- Each chapter names a block's provenance once: `Name — mode — URL` (or `Name — own — <defining spec chapter>`).
- The table lives in [chapter 3](../spec/03-components.md#32-full-provenance-table).
- Disallowed licences appear only as **idea**; Kumoren Engine is **own**.

## Consequences
- A new dependency without a row fails review.
