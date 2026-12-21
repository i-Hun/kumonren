# ADR-0015: Architecture template: Coder and JupyterHub for agents, GitLab Runner for jobs, Databricks for the plane split

Status: proposed (20 December 2026). Comparison: [references.md](../references.md).

## Context
The owner asked to reuse the architecture of mature self-hosted platforms run for a thousand people.

## Decision
- Coder/JupyterHub: thin control plane, one isolated place per user from a template, stop on idle.
- GitLab Runner: executors by labels, job-scoped credentials.
- Databricks: compute dials out; teams as assignment units; service principals; usage tables. Both planes run at the customer.
- Backstage: owner and lifecycle on records. Dictator: keys outside the agent, `deny < confirm < allow`.
- None is used as a component.

## Consequences
- Delegated credentials, event wake-ups and token cost are our own design.
