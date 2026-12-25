# ADR-0034: Approval card and scopes

Status: accepted 2026-12-20. Closes review B14.

## Context
Unclear what one click permits, who may click, and which channel's answer wins.

## Decision
- One durable hub row rendered by web and Mattermost.
- "Approve" is `once`; `session` is bounded; `always` only requests a managed grant.
- Answers need verified identity, audience, matching version and hash, before deadline.
- First valid write wins; timeout = deny; changed parameters give `approval_stale`.
- Tool approval ≠ task acceptance; a retry after consumed `once` needs a fresh card.
- Rules: [§5](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/05-identity-and-security.md).

## Consequences
- Checks: `AT-B06`/`AT-B14`.
