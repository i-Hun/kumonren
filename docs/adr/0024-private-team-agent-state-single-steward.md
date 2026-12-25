# ADR-0024: Private team-agent state, single steward, derived-data ACL

Status: proposed 2026-12-20. Closes review B03, B04. Refines [ADR-0020](0020-memory-layer.md).

## Context
A shared team bank leaked members' content; derived data lost its sources' readers.

## Decision
- Conjunctive ACL tags on every item; untagged writes refused; unknown provenance denies.
- Derived readers = intersection of input readers; tags checked at every recall, read, restore and export.
- Team-agent working state (`ta:`) is private per caller.
- One steward publishes a specific version into `t:`; consent is not declassification.
- Rules: [§8](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/08-memory-and-knowledge.md) §8.4–8.6.

## Consequences
- Team agents share only steward-published content. Errors: `memory_unavailable`, `acl_widening_denied`, `steward_unassigned`.
