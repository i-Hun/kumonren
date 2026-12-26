# ADR-0104: Agents start from templates that come with the hub

Status: proposed 2026-12-26, together with its code. Extends [ADR-0059](0059-agent-is-one-text-file.md).

## Context
A new team faces an empty `AGENT.md` and does not know what a good one says.

## Decision
- A few templates are part of the hub's code. A template is the text of an `AGENT.md` without its name, and a test saves each as a draft, so the usual check passes it in CI.
- `GET /api/v1/agent-templates` gives the texts for a scope, under the name that the person chooses. Saving one as version 1 is the usual way to a draft: review, publishing and use stay as they are.
- A template is copied, not linked. An upgrade changes templates, never agents made from them.
- A template gives no right, as any agent. The hub says which of its tools the installation and the person do not have in the scope; the agent works without them.
- A template names tools of the hub and, where it needs an outside system, a server by its role, such as `tracker/*`. The person puts in what their server is called.

## Alternatives
- **Records of the company in the Skill Hub, made at install.** An upgrade would have to change records that people may have edited.
- **A route that makes the draft itself.** A second way to save a text, with the same conflicts to handle.
- **Files read at start.** Files that can be missing or broken, for three short texts.

## Consequences
- A new or better template needs a release. A team that wants its own template shares an agent.
- A server of another name is reported as missing although it does the job.
