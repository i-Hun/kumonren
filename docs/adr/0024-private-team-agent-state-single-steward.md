# ADR-0024: Private team-agent state, single steward, derived-data ACL

Status: proposed (20 December 2026). Closes review B03, B04. Refines [ADR-0020](0020-memory-layer.md).

## Context
A shared team bank leaked members' content, and derived data lost its sources' readers.

## Decision
- Conjunctive ACL tags on every item; untagged writes refused; unknown provenance denies.
- Derived readers = intersection of input readers; tags checked at every recall, read, restore
  and export.
- Team-agent working state (`ta:`) is private per caller.
- One steward publishes a specific version into `t:`; consent is not declassification.
- Rules: [chapter 8](../spec/08-memory-and-knowledge.md) §8.4–8.6.

## Consequences
- Team agents share only what a steward published.
- Errors `memory_unavailable`, `acl_widening_denied`, `steward_unassigned`.
