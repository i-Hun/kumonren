# ADR-0035: Provenance modes for every component

> Post-probe amendment to `5d6d9df`: §3.2.1 replaces row-only acceptance with a bidirectional crosswalk and negative controls.

Status: accepted (20 December 2026)

Closes review B15.

## Context

Kumoren is assembled from upstream projects (Hindsight,
LiteLLM, agentgateway, Gleam, Wisp, Mist, Oban OSS, Vue, Nuxt, PostgreSQL and others), from
ideas taken from other products (JupyterHub, Coder, Multica, the Unity Catalog
ontology, the Nacos AI resource model) and from our own code. The earlier
specification grouped these loosely with words such as "embed" and "bundle"
and did not consistently cite sources. The independent review (B15) found that the
line between what we take, what we extend and what we write was not
checkable: a reader could not tell whether Hindsight was patched, whether the
LiteLLM enterprise directory was shipped, whether Multica code was reused, or
whether "own" parts were in fact borrowed without credit.

Kumoren is fully open source ([ADR-0021](0021-fully-open-source.md)). An
outside company must be able to install and run it without the vendor and
without us. That requires a clear licence position for every shipped part and
a clear owner for every upgrade.

## Decision

Every component named as a building block in the specification carries
exactly one of four provenance modes, with these exact labels:

| Mode | Meaning | Required fields |
|---|---|---|
| **adopt** | Upstream code or a published protocol taken as is, unmodified, version pinned | URL, licence, pinned version or digest |
| **adopt+extend** | Upstream modified by a patch proposed upstream; separate public API plugins leave upstream adopt | URL, licence, the extension point, a separate **own** row for the extension |
| **idea** | Only the model or idea is taken; our own code; no upstream code, UI resources or assets are copied | Primary URL, dated edition or revision, licence or explicit unknown rights without reuse grant, borrowed idea (§3) |
| **own** | Our design and code, no external reference | "own, specified in this spec"; URL = the defining spec chapter |

Rules:

1. The full table lives in [chapter 3](../spec/03-components.md#32-full-provenance-table)
   with columns Layer, Component, Mode, Reference, URL, Licence, What we
   write. The specification index carries a copy made by the integrator.
2. Each chapter mentions a building block's provenance once, in the form
   `Name — mode — URL` (or `Name — own — <defining spec chapter>`).
3. An **own** row links to the spec chapter that defines it. Every other row has a
   URL checked to resolve; no URL is invented.
4. A component that is adopted and extended is two rows: upstream and our
   extension. Extending through a public API is not a fork; a patch to
   upstream code changes the mode to **adopt+extend** and names the patch.
5. Code under a licence outside the allowed list of chapter 3 (for example
   AGPL, source-available, or licences with hosting or field-of-use
   conditions) may only appear as an **idea** row; nothing from it is shipped.
6. For every adopted or extended upstream, the table names the upgrade owner;
   idea rows record the commit or version at the time of borrowing.

Kumoren Engine is **own** (ADR-0014). Hermes is only a historical functional
reference; FreeHand is an **idea** reference for a minimal ReAct loop. Neither
is an adopted runtime or a source of shipped code.

## Rejected alternatives

- **Free-text "based on" notes per chapter.** This is what B15 criticised:
  not checkable, inconsistent across chapters, and silent about licences.
- **Two modes only (external / own).** Hides the difference between shipping
  upstream code and borrowing an idea, which is exactly where licence risk
  sits (Multica, Coder, LiteLLM enterprise).
- **SBOM only.** An SBOM lists what is shipped, not what was borrowed as an
  idea and not who owns the extension. It is kept as a release artifact in
  addition to this table, not instead of it.
- **Fork upstreams into our organisation.** Makes upgrades our burden and
  blurs credit; public extension points plus upstream-first patches are
  enough for Hindsight and LiteLLM.

## Consequences

- Chapter 3 becomes the single place where licences and versions are
  reviewed; other chapters link to it.
- The release manifest carries digest, licence, SBOM and outbound-call switch
  per image, and URL, licence and digest per model file.
- CI gets three checks: licence scan against the allowed list, a clean build
  without private registries, and a similarity check on idea-derived modules.
- Adding a dependency requires adding a row; a pull request that adds a
  dependency without a row fails review.
- Ideas from projects with restrictive licences (Multica, Coder) remain
  usable as ideas only; contributors must not copy their code or assets.

## Verification

- A script lists components mentioned in chapters 1–16 and compares them with
  the rows of chapter 3; no missing rows.
- Every non-own row's URL returns HTTP 200 after redirects at release time.
- The licence scan of all images reports only allowed licences; no file from
  the LiteLLM `enterprise/` directory or from Multica is present.
- Every **adopt+extend** row has a matching **own** row for the extension.