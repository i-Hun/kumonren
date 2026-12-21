# ADR-0034: Approval card and scopes

Status: accepted (20 December 2026). Closes review B14. Post-probe amendment to `5d6d9df`.

## Context
It was unclear what one click permits, who may click and which channel's answer wins.

## Decision
- One durable hub row rendered by web and Mattermost.
- "Approve" is `once`; `session` is bounded; `always` only requests a managed grant.
- Answers need verified identity, audience, matching version and hash, before deadline.
- First valid write wins; timeout = deny; changed parameters give `approval_stale`.
- Tool approval ≠ task acceptance; a retry after consumed `once` needs a fresh card.
- Rules: [chapter 5](../spec/05-identity-and-security.md).

## Consequences
- Checks are `AT-B06`/`AT-B14`.
