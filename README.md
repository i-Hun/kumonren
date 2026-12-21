# Kumoren

Open-source platform for company AI agents: a personal agent with memory for every employee and shared team agents, installed and run by the company itself in its own Kubernetes or on one machine. Apache-2.0, no enterprise edition.

Design draft. G0 is unsigned. The [three local probes](docs/spec/upstream-boundaries.md#5-local-turn-probes--evidence-not-release-tests) are not a working distribution.

Start with [two synthetic Atlas reports and a manual comparison](docs/spec/16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs). The owner accepts the text before implementation. Real data requires G2. Standard delivery is required; offline is a separate tested claim, not implied by self-hosting.

- [Specification](docs/spec/README.md): technologies, layers, infrastructure, rollout, build or adopt, open questions.
- [Architecture](docs/architecture.md) and [diagram](docs/architecture.html).
- [Decision records](docs/adr/README.md).
- [Reference platforms](docs/references.md).

## Docs

The specification says what the product must be; these files say what is decided and
built per engineering area. They cite the spec and ADRs and never replace them.

- [Engineering canon](docs/ENGINEERING.md) — modules, commands, errors, state transitions, and what is not machine-checked.
- [Data schema](docs/SCHEMA.md) — tables, transitions and invariants of the `prototypes/delegation-handoff/` slice; not the hub schema.
- [Stack](docs/STACK.md) — pinned versions in `prototypes/delegation-handoff/` and where they sit against the specification.
- [Design canon](docs/DESIGN.md) — UI decisions from §17; mockups are illustrations, no token system yet.
