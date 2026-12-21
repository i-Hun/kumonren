# 16. Acceptance and release

**Storage gate.** Reject a serving policy limited to `artifacts/`. With the §11.8 minimum
permissions, run a job and verify its log, digest object and result through authorized Hub
reads. Deny reads by a different principal without a grant and writes outside allowed prefixes.

**Mandatory gates.** Run [WS-01 through WS-12](19-workspace.md) including cron replay,
private Planner visibility, handoff revocation and independent session cancellation.
Run [ADR-0038](../adr/0038-module-contracts.md) negative boundary fixtures and adapter
substitution tests in CI. Reject consumer edits, private data leaks, model substitution
and uncertain effect replay. Exercise [MemoryPort](08-memory-and-knowledge.md) with
and without optional capabilities. The BOARD handoff of 16.7 `B02`, KL-1..3 including old-index
revocation, and Atlas I1–I6 are gate evidence, not demos: a missing private Planner, a stale index
answer or an unrepeatable Atlas run fails the gate.

Purpose: this chapter defines when a Kumoren release may be published and when an installation may
receive real data, real users and the pilot cutover. It specifies the independent install
scenarios, the release criteria, the open-source release kit (licence, NOTICE, SBOM, signing,
documentation) and an end-to-end acceptance matrix that maps every review blocker B01–B15 to the
chapter section that closes it and the test that proves it. The chapter adds no new mechanism; it
collects the checks the other chapters define and states which of them gate what.

## 16.1 Building blocks and provenance

| Building block | Provenance | Used for |
|---|---|---|
| Syft — adopt — https://github.com/anchore/syft (Apache-2.0) | adopt | SBOM generation per image and per source tree (SPDX JSON and CycloneDX JSON) |
| Grype — adopt — https://github.com/anchore/grype (Apache-2.0) | adopt | vulnerability scan of every release image against its SBOM |
| cosign — adopt — https://github.com/sigstore/cosign (Apache-2.0) | adopt | signing of images, Helm chart OCI artefacts, SBOM and provenance attestations; key-based mode, so offline verification works |
| SLSA provenance format — idea — https://slsa.dev/spec/v1.0/provenance (Community Specification License 1.0) | idea | shape of the build provenance attestation; our CI writes it |
| REUSE specification — idea — https://reuse.software/spec/ (CC-BY-SA-4.0, docs) | idea | per-file licence headers and the `LICENSES/` directory |
| Kind — adopt — https://github.com/kubernetes-sigs/kind (Apache-2.0) | adopt (test only, not shipped) | clean clusters for install scenarios in CI |
| Release pipeline, acceptance runner `kumoren-acceptance`, release manifest | own, no reference | everything else in this chapter |

Licences follow [chapter 3](03-components.md#35-licence-policy-and-supply-chain). Nothing in this
table is shipped inside a Kumoren image. Q03 (cosign) is an external CLI. The hub verifies DSSE via pinned OTP crypto (I07), not a cosign library. Reject a missing I07 SBOM or NOTICE entry and test against publisher fixtures ([chapter 9](09-registry-skills-mcp.md#96-signing)).

## 16.2 Gates

The review fixed the order of gates. Each gate is a recorded decision with a report; a gate cannot
be passed for a release whose earlier gate failed.
At G0 attach a contract register to the signed report: for each disputed rule name its owner,
canonical section, consumers, superseded text and negative case. Lint for missing or duplicate
canonical entries and broken references; compare active ADRs, chapters and fixtures for meaning.
An unresolved discrepancy (for example two transaction owners) blocks signature even if links pass.
The G0 record also names the claimed §16.3 profile selection: `standard` is mandatory, and `offline`
is listed only when explicitly claimed, otherwise recorded as `not offered`.

| Gate | What may happen after it | Blockers that must be closed | Who signs |
|---|---|---|---|
| G0 — text acceptance | implementation starts against this specification | frozen synthetic pair and timed manual baseline and signed I1 thresholds (§16.2), AT-B15 text including deletion controls, chapter acceptance lists and explicit §16.3 profile selection; no unresolved contract conflicts | project owner |
| G1 — release candidate | a release candidate is tagged and published as a pre-release | G0, §3.7 measured pass and B15 build checks; all applicable automated tests of 16.6 green with synthetic pilot inputs; release kit complete (16.5) | release manager |
| G2 — real data | an installation may receive real users and real company data | G1 and B01–B10 | project owner and security contact of the installing company |
| G3 — pilot cutover | the pilot team switches from its old hub ([chapter 15](15-pilot-and-rollout.md)) | B12, B13, B14, and G2 | pilot lead |
| G4 — purchase and expansion | hardware is ordered and waves beyond the pilot start | G3 and B11, with the capacity report from pilot measurements | platform owner |
| G5 — general availability | the release is marked stable | G4 evidence plus the independent install scenarios of 16.3 and the upgrade path of 16.4 | release manager |

The release manager stores global decisions in `release/<version>/gates.yaml` with gate, date,
report links and signer. G2/G3 instead live in the customer's protected append-only store at
`installations/<id>/<generation>/<release_digest>/gates.yaml`, not in a public repository.
Local signers append via the installation operator; the hub verifies the signed chain against
pinned company keys, including on offline media import. Each decision names installation ID,
distribution profile, installation generation, matching preflight/postflight report IDs,
hash of the effective configuration (values, issuer, adapter settings) and
signer; another installation or a changed configuration does not inherit them. A waiver names the
check code, reason, expiry and signer and never replaces G2 or an unwaivable check. The admin screen
of an installation shows which gates the installed release has passed; an installation of a release
without its own G2 shows a banner "not for real data".
Absence, rollback or invalid evidence blocks real-data admission (not just a banner) and G3
also fences live cutover. Only explicit §12 waivable checks qualify; no gate, signer, profile
proof or mandatory test can be waived. Test replay across two installations, offline import
of a previous generation and a config change after G2. Record only non-sensitive evidence
references when evaluating G4/G5, never transfer a local authorization.

For missing predecessors apply §16.4.1 only. After G0 and before testing the first RC,
the release manager signs a private non-RC executable `1.0.0-bootstrap.1` and its own
synthetic acceptance report. Archive both by digest in immutable staging with signatures
referenced in the gate file. This fixture grants no release or installation gate.

### 16.2.1 Build order: compare two Atlas runs

Use this order, not repository creation order. Each row requires the previous pass. Before G0
only prepare synthetic fixtures and a manual baseline; no product work or real credentials.
Freeze two reports, their digests, expected deltas, citations, forbidden fields and one allowed
aggregate. Have an operator time the manual comparison including verification. At G0 freeze and
record a positive time saving target, per-confirmed-task cost ceiling, trial counts and failure
limits. Missing targets, any unauthorized byte, extra effect, missed delta, invented citation or
unexplained debit fail the slice. Keep traces, versions and rollback evidence for every row.

| Step | Result and test | Stop and rollback |
|---|---|---|
| I1 after owner G0 | One principal, agent, model route and read tool. Hub mediates the two reports; Engine returns cited differences, private draft and audit. Persist with short transactions around inference, never across it. Use a fresh agent per trial without history, shared cache, recall or answer access; score blindly out of band. Seed the reference in an inaccessible bank and reject leakage. | On mismatch or missed value target, disable the route and retain manual comparison. |
| I2 | Interrupt SSE, Stop, kill Engine, change leader and retry by cursor. Distinguish cancellation from a lost reply. One committed answer on success, no duplicate approval, one settlement per attempt or full hold (§10). | On duplicate, gap or released uncertainty, freeze retries and inspect the ledger; return to read-only I1. |
| I3 | Add a denied second user, revoke the first and test warm search, hints, counts, card, range, SSE, old link and memory after restore. Require §13 head proof and A/B caller isolation (§6). | Any leak or missing proof closes admission. Destroy warm pods, isolate restored copies and repeat with fresh fixtures. |
| I4 | One `once` approval for the aggregate digest only. Separate synthetic recipient and database; lose the request or reply around commit, revoke, fail over, restore before intent. Count sends, effects and probes there. Require AT-B06/B09/B14 below. | On unknown block unsafe retry and new keys. Isolate sender, retain evidence and reconcile manually; never undo by sending again. |
| I5 | Two concurrent agents and same-agent queue; schedule to card versus job, Planner start race, Workspace and Team board. Run BOARD (§7.10 items 19–22) and WS-01–12 including denied controls and cross-user residue tests. | On duplicate start or wrong viewer/payer, suspend triggers, drain safely and revert to the last isolated scenario. |
| I6 → G1 | Complete remaining v1 journeys including KL-1–3 (§8.12), delegation, memory, compute, channels and install. Run §3.7, §16.6, automated B rows and §18 mixed-version/rollback on pinned builds. | Missing evidence or regression blocks tagging. Revert compatible pins and repeat affected tests twice. |
| G2 → G3 | After signed G2 only, controlled onboarding; rehearse cutover under §15 with one sender, rollback inventory and fresh checks before G3. | On a §15 stop, fence both sides; restore the old sender only after reconciliation and explicit clearance. |
| G4 → G5 | After G3 measure four weeks, repeat sizing, value and fault tests, then obtain G4 before expansion. Require independent installs and upgrade/rollback for GA. | On capacity or value miss halt waves; on install or rollback failure withhold stable, keep the last supported set. |

At every step compare confirmed quality and total verified user time with the baseline. Charge
model, compute, storage, traffic, failed attempts and operator time over **confirmed** tasks;
zero confirmations is a failure. Report incomplete fraction and operator minutes separately.
For I4 compare manual reconciliation with an authorized receipt lookup on independent copies,
identical inputs and limits, alternating order. Stratify normal, lost reply, revoked and PITR;
never weight injected faults as production prevalence. Full revocation must stop both arms.
Report `needs_human` and probe availability per top five tools in pilot. Keep manual resolution
unless observed frequency and savings cover automation and support without safety regression.
No unsafe retry control. Recheck cost and time at pilot scale before expansion.

## 16.3 Independent install scenarios

An independent installer is a person outside the core maintainers who did not write the chart or the installer and who gets only
the versioned documentation and selected kit. Each scenario is run on a clean environment; the
installer records every point where they needed help, and every such point becomes a documentation
or installer fix before G5.

| ID | Scenario | Environment | Rights of the installer | Pass criterion |
|---|---|---|---|---|
| IS-01 | Clean namespace, company services | Kubernetes, external PostgreSQL and S3, company OIDC, profile kit | namespace `admin` RoleBinding only, after the printed cluster-admin step | the test of [chapter 12](12-installation.md#1214-test-on-a-clean-namespace-without-cluster-admin) passes; first user admitted; no help needed |
| IS-02 | Pilot options | Kubernetes, bundled Keycloak, bundled CloudNativePG and SeaweedFS, Mattermost | as IS-01 plus the operator step for CloudNativePG | no preflight contact with bundled endpoints; postflight incl. `PO-KC-01` and `PO-MM-01` pass; first agent answers in isolated synthetic Mattermost, never via the live pilot sender |
| IS-03 | HA stand | two hub replicas (leader and standby; more than two is rejected in v1, [chapter 12](12-installation.md#125-helm-values-reference)), PostgreSQL with a synchronous standby, versioned object store, two agent node pools | as IS-01 | postflight passes; leader failover test of [chapter 4](04-planes-and-contracts.md#4115-failover-sequence) passes on the installed stand |
| IS-04 | Air-gapped | no traffic beyond the installation boundary, company CA, local registry mirror | as IS-01 | bundle verified with cosign offline; embeddings and reranker load from local files; `PO-OUT-01` zero undeclared attempts |
| IS-05 | Single node | Docker Compose profile `trial` on one machine | local user | first result within 15 minutes of starting the download; the trial banner is shown; nothing in the profile claims production readiness |
| IS-05a | Local isolation | Compose `single-node`, rootless runner (§12.9) | non-root operator | repeat B05/B12 including credential, socket and direct egress denials; disable unsafe execution |
| IS-06 | Helm only | as IS-01 using the chart client check (12.6), then `helm upgrade --install` and `POST /api/v1/admin/checks:run` | as IS-01 | report codes, order and results identical to IS-01 |
| IS-06a | Identity split | repeat IS-01/02/06 with unprivileged default SA | remove installer Job creation, then separately remove probe report patch | each fails before release workloads; identify subject, namespace, resource and verb; no credential copied to the Job |
| IS-07 | Negative installs | variants of [chapter 12](12-installation.md#1214-test-on-a-clean-namespace-without-cluster-admin) item 5 | as IS-01 | each variant stops with its documented error code before creating the affected objects |
| IS-08 | Restore elsewhere | new cluster, signed values, backup, independent current head, replay evidence and §13 prerequisites | as IS-01 plus §13.8.1 secrets, KMS unwrap and scoped hub recovery identities | `kumoren restore` and the drill of [chapter 13](13-operations-and-recovery.md#139-isolated-restore-drill) pass; measured RPO and RTO recorded |

**Profile matrix (normative).** Record the signed profile list, candidate digests, stand,
installer identity, flows and every result separately. Standard is mandatory. An absent offline
claim is `not offered`, never a pass. Adding a claim requires the full independent run even on a patch.

| Profile | Every candidate before G1 | Independent evidence for G5 | Sources and egress |
|---|---|---|---|
| `standard` | IS-01 online, 02, 03, 05, 05a, 06, 06a, 07, 08 | same set | signed standard kit (§12.10); declared installer/node sources only, no added runtime rights |
| `offline` (additional claim) | repeat 01 locally, 02, 03, 05a, 06, 06a, 07, 08 inside the boundary; add IS-04 | same offline set | signed §12.10 archive in addition; all dependencies local; no internet, including at startup, upgrade or rollback |

Use CI with clean namespaces and real HA/restore stands where required. For each major an
outside installer runs every applicable scenario without coaching; for minor/patch reuse only
unchanged scenarios from that major with a signed impact comparison. Repeat changed paths and
record time, errors and fixes. Never substitute a maintainer run. IS-05 is a standard trial only.
For both profiles enforce §11.9 and PO-OUT-01, including denied attempts. Test missing artifacts,
wrong signature, mixed digests, direct DNS and telemetry; require rejection, no fallback and
no admission. Run §18 N/N−1 and rollback with the selected kit. A failed claim blocks that
candidate; removing it requires a new manifest, docs and rerun, not a waiver.

## 16.4 Release criteria

### 16.4.1 Versioning

**Bootstrap for all R−1 gates (including chapter 18).** Before the first RC sign and archive a
separate earlier executable baseline with old clients, contracts, images, seed records, deny ledger,
backup and schema digests. Require real schema evolution: run mixed versions, upgrade and roll back
with new writes and retained prohibitions. This tests migration, not public compatibility. Always
restore the candidate too. Signed publication history alone establishes missing predecessors;
substitute baseline only for genuinely absent slots. First patch also tests its released base;
next minor tests actual prior minor; next major restores prior major backup. Missing published
artifacts, self-comparison, unreadable formats or lost denials fail release.
Releases follow semantic versioning: `MAJOR.MINOR.PATCH`. Components publish independently. A distribution version pins their exact versions
and digests in `compatibility.yaml` and the signed release manifest (18.8); an independent
patch does not change an installed set or bypass distribution tests. The supported upgrade path is from `R−1` (previous minor) and from the minors
listed in the release notes ([chapter 13](13-operations-and-recovery.md#133-upgrade)). Public
contracts follow [chapter 4](04-planes-and-contracts.md#410-versioning-and-compatibility): a
breaking change in API v1 is a new major version of the contract, not of the release alone.

### 16.4.2 Criteria per release type

For every version type the target is the highest gate claimed for the intended deployment:
G1 for a prerelease only, G5 for a stable release (including patches), plus fresh local
G2/G3 before the corresponding use. A patch intended for several sites covers the maximum
required stage, not the least. The **candidate set** is every applicable G1 cell in §16.3,
without reuse; independent G5 coverage of those cells follows that section's reuse rule.
For a UI-only patch rerun affected independent journeys and sign the comparison for each
unchanged cell; missing impact evidence forces rerun. Apply §16.4.1 to every R−1 reference.

| Criterion | Patch | Minor | Major |
|---|---|---|---|
| Unit, contract and property tests | green | green | green |
| Acceptance lists of all chapters, automated part | green | green | green |
| Blocker matrix 16.7, every row gated at or before the release's target gate | green | green | green |
| Agent eval suites and regression gates ([chapter 14](14-performance-and-quality.md#148-agent-evals-and-regression-gates)) | green for the changed runtime or model routes | green | green |
| Fault tests `TP-Q-05`, `TP-Q-06`, `TP-SC-07` | changed areas | green | green |
| Scale tests `TP-SC-03`…`08` | — | green | green |
| Upgrade from `R−1` with data, then rollback to `R−1` | green | green | green |
| Isolated restore drill | green | green | green, on the release candidate and on the previous major's backup |
| Independent install scenarios 16.3 | candidate set; independent coverage at G5 | same as patch | candidate set; full independent run at G5 |
| Licence scan and clean build without closed packages ([chapter 3](03-components.md#35-licence-policy-and-supply-chain)) | green | green | green |
| Vulnerability scan | no unreviewed critical or high finding | same | same |
| Release kit 16.5 complete and signed | yes | yes | yes |
| Release notes with migration notes | yes | yes | yes, with the removal list |

"Green" means all tests pass on two consecutive runs of the same commit; a flaky test is fixed or
quarantined with an issue and an owner, never ignored, and a quarantined test that covers a blocker
row blocks the release.

### 16.4.3 Vulnerability policy

A finding of severity critical or high in a shipped image blocks the release unless a written
assessment shows the vulnerable code is not reachable, signed by a maintainer other than the
author of the change, and stored in the release directory with an expiry date no later than the
next minor release. A fix release for a critical finding in a supported release is published as a
patch; supported releases are the current minor and the previous minor.

### 16.4.4 What does not block a release

Open items listed in the chapters' "open items" sections, as long as each has an owner and the
behaviour while the item is open is specified (for example, the second active hub
decision `TP-SC-09`). The release notes repeat them.

## 16.5 OSS release kit

Every release publishes the standard kit. All offline archive requirements below apply only to the additional §16.3 claim. The kit is complete or the release is not published.

### 16.5.1 Licence and NOTICE

| Item | Content |
|---|---|
| `LICENSE` | Apache-2.0 full text, in every Kumoren repository ([ADR-0021](../adr/0021-fully-open-source.md)) |
| `NOTICE` | the project copyright line; attributions required by Apache-2.0 dependencies that ship a NOTICE; a list of bundled third-party components with licence and URL, generated from the SBOM and checked by CI against the provenance table of [chapter 3](03-components.md#32-full-provenance-table) |
| `LICENSES/` | the full text of every licence that appears in shipped code (REUSE layout) |
| File headers | SPDX identifier `Apache-2.0` and the project copyright in every source file; CI fails on a file without a header or with a foreign copyright header in an idea-derived module |
| Model files | each bundled embedding and reranker file is listed with URL, licence and digest in the release manifest; files whose licence forbids redistribution are not bundled, and must have a licensed local replacement for offline or that claim fails |
| Credits | `docs/references.md` lists every idea source with URL, licence and what was borrowed (provenance mode `idea`) |

There is no enterprise edition, no licence key and no closed component; a feature that would need
one is not part of Kumoren.

### 16.5.2 SBOM

- One SBOM per image (SPDX JSON and CycloneDX JSON, generated by Syft from the built image) and one
  per source repository (Gleam `manifest.toml` for hub and Kumoren Engine, `mix.lock` for the
  Elixir FFI, the `kumoren-ui` package lock and Go modules where present).
- The SBOM is attached to the image in the registry as a signed attestation and included in the
  offline bundle.
- Inventory source-only development tools separately. Enforce §3.5 against the complete shipped
  closure (images including base layers, UI assets, chart, archives and bundled binaries or models).
  Unknown or disallowed shipped licences and missing evidence block release. Test a dev-only
  package absent from deliverables, then copy it into a layer: only the latter fails this gate.
- The release manifest lists, per image: digest, SBOM digests, licence summary, the outbound calls
  the component can make and how they are disabled.

### 16.5.3 Signing and provenance

| Artefact | Signed with | Verified by |
|---|---|---|
| Container images | cosign, project release key | installer (`kumoren install` verifies every image signature before creating objects; a failure stops the install) and postflight `PO-REL-01` (running digests equal the signed release manifest); admission policy in the company cluster if present |
| Helm chart (OCI artefact) | cosign | installer; `helm` users with `cosign verify` as documented |
| SBOM and SLSA-style provenance attestations | cosign | auditors; offline with the published public key |
| Offline bundle | detached cosign signature over the bundle manifest; each file listed with SHA-256 | `kumoren bundle verify` without network |
| Git release tags | signed tags | maintainers and packagers |

The release public key is published in the repository, on the project site and in the offline
bundle; a key rotation is announced in two consecutive releases and both keys verify during the
overlap. Signing happens only in the release pipeline, from a protected branch, with the private key
in a hardware-backed store; no maintainer laptop holds it. The provenance attestation records
source commit, builder identity, build parameters and the digests of inputs.

**Emergency revocation overrides overlap.** On loss or suspected compromise stop publication,
revoke the key without overlap and quarantine affected kits. An independently pinned recovery
root signs monotonically numbered trust snapshots (revoked IDs, replacement keys, validity
interval). Require the current snapshot from an independent channel before install, upgrade,
rollback and promotion, also via controlled offline import with an independently confirmed
minimum serial. Persist the highest serial outside the kit and restore domain. Reject missing,
expired, rolled-back or unverifiable status, uncertain time and revoked signatures regardless
of signing date. Notify installed sites, freeze affected promotions and reverify supported
artifacts from trusted inputs before re-signing and reissuing kits. Test a pre-incident offline
kit and a forged new kit with the old key, including during planned overlap: both fail before
object creation. A replacement bundle cannot supply its own trust root.

### 16.5.4 Documentation

| Document | Audience | Must contain |
|---|---|---|
| Installation guide | operators | the three stands, cluster-admin step, preflight and postflight codes with fixes, offline install ([chapter 12](12-installation.md)) |
| Operations guide | operators | upgrade, rollback, key rotation, backup, restore, drill, runbooks, alert list with runbook links ([chapter 13](13-operations-and-recovery.md), [chapter 14](14-performance-and-quality.md#147-alert-rules)) |
| Capacity guide | platform owners | the per-dimension method and the calculator ([chapter 14](14-performance-and-quality.md#143-per-dimension-capacity-of-the-agent-pool), [ADR-0031](../adr/0031-capacity-sizing.md)) |
| Migration guide | teams with an existing agent tool | inventory, rehearsal, cutover and rollback ([chapter 15](15-pilot-and-rollout.md)) |
| User guide | employees | first result, models, approvals, memory, teams, Mattermost |
| API reference | integrators | OpenAPI of API v1, event schema, error catalogue ([chapter 4](04-planes-and-contracts.md)) |
| Security notes | security teams | threat model, data flows, retention, how to report a vulnerability (`SECURITY.md`) |
| Release notes | everyone | changes, migrations, removals, known issues, open items, gate status |
| Contributor guide | contributors | `CONTRIBUTING.md`, Developer Certificate of Origin sign-off, code of conduct, provenance rule for borrowed ideas |

Documentation is versioned with the release; the documentation link in the admin screen points to
the version that is installed.

### 16.5.5 Publication

G1 authorizes publication of the pre-release, not the reverse. Test the staged immutable candidate
without a public tag; the G1 decision must precede the first push. Publish that candidate in this order: images and chart pushed by digest, SBOM and
provenance attached, signatures verified from a clean machine, claimed archive reverified against the staged G1 digest,
documentation published, release notes published, tag pushed. A failure at any step stops
publication; nothing already pushed is marked as a release until the last step succeeds.

## 16.6 Test levels

G1 runs the [upstream boundary tests](upstream-boundaries.md) against the actual pinned images.
Archive manifests, negative traces and counters for every boundary case. Static checks and doubles alone cannot satisfy
this gate. `AT-ENGINE` (G1): verify a single signed Kumoren Engine release on BEAM/OTP: no alternate engine,
third-party runtime hooks, executable skills, plugin loading or self-update path. The UI remains
Vue/Nuxt/Pinia against the Wisp/Mist HTTP and SSE contract.

Require the compiler diagnostics and positive controls of `TP-STK-08`…`10` for each Gleam build.
Also require `TP-STK-11`…`12` and `TP-Q-09`…`10` on the real OTP supervision tree, Oban OSS and
PostgreSQL. Archive typed decode failures, restart and stream traces, rollback/commit evidence,
retry counts and stale-epoch denials. The earlier probe runs in `gleam-probe.md` and
`oban-probe.md` neither satisfy the five §3.7 measurements nor waive these gates. A green compiler is not evidence of runtime safety.

For initial v1, G1 uses versioned synthetic workspace sizes and turn rates and tests the
pilot report collector on fixtures. These are not pilot observations. G2 permits controlled
real-data onboarding, not cutover. After G3 collect four weeks of TP-SC-01, repeat TP-SC-02/03
and dependent loads on HA with those inputs and sign off the capacity report for G4.
G5 needs all §14.9 results, not hardware purchase or expansion itself. A changed candidate
invalidates affected evidence; rerun those checks before promotion.

| Level | What | Where | When |
|---|---|---|---|
| Unit and property | modules of hub, runtime, UI | CI | every change |
| Contract | API v1, event schema, runtime API, turn token, error catalogue; recorded fixtures shared by hub, `kumoren-ui` and Kumoren Engine | CI | every change |
| Component | hub against real PostgreSQL, Hindsight, LiteLLM, agentgateway, egress proxy in containers | CI | every change to the hub |
| Acceptance | each chapter's "Acceptance" list, automated where possible | `kumoren-acceptance` on Kind | release candidate |
| Fault | Toxiproxy, pod kills, leader freezes ([chapter 14](14-performance-and-quality.md#149-test-plan-from-review-3)) | dedicated stand | minor and major; affected fault tests on patches too |
| Scale | `TP-SC-*` on the HA test stand with the model double | dedicated stand | minor and major |
| Evals | agent suites and gates | eval stand | runtime, model route or skill changes; release candidate |
| Install | 16.3 | Kind and an outside environment | release candidate; full set for majors |
| Drill | isolated restore drill | dedicated stand | every candidate including UI and recovery patches (§16 profile matrix governs; reuse only independent installer evidence as above) |

Every test of the blocker matrix has a stable identifier and is in the acceptance runner; the
release report lists each identifier with its result and the commit tested.

## 16.7 End-to-end acceptance matrix (B01–B15)

The matrix is the review's checklist turned into tests. A row is green when every listed test
passes on the release candidate. "Gate" is the gate of 16.2 at which the row must be green.

| Blocker | Problem (short) | Closed in | ADR | Test (identifier and pass criterion) | Gate |
|---|---|---|---|---|---|
| B01 | revoking access did not stop background work | [5.6](05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check), [5.7](05-identity-and-security.md#57-revocation), [5.8](05-identity-and-security.md#58-offline-grants-and-schedules), [12.7.3](12-installation.md#1273-idpstatus-disable-test) | [0022](../adr/0022-background-start-check-and-revocation.md) | `AT-B01`: disable a user in the IdP with a schedule, a queued job and a delegated call pending; no background start after the bound of 5.7.2; the agent of a service whose owner is revoked becomes `suspended`; install with an IdP that keeps refresh tokens gives `adapter_does_not_detect_disable` | G2 |
| B02 | no delegation v1; a plain team call changed the payer | [7.4](07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02), [7.5](07-team-agents-and-tasks.md#75-audit-of-delegation-chains) | [0023](../adr/0023-synchronous-delegation-v1.md) | Mockup 08: compare adjacent granted sets for tools and audience; neither grows. `AT-B02`: on A→B→C keep the authorized root payer and one §10 reservation with bounded sublimits, never a fresh B budget; depth and fan-out limits hold, the chain is audited end to end; with authorized audiences B returns to A (not a new delegation): a clarification round and a return result carry the exact run revision; B's private Planner is invisible to A and C; a human may perform the result acceptance; a call without the delegation contract or required principal grant produces no start or debit; private canaries never escape; in separate negative runs at each hop use disjoint audiences and verify zero text, links or attachments in thread, web and DM, including to the caller | G2 |
| B03 | shared experience bypassed the single steward | [8.5](08-memory-and-knowledge.md#85-team-agent-private-working-state-ta-closes-b03), [8.6.3](08-memory-and-knowledge.md#863-beforeafter-visibility-b03-test) | [0024](../adr/0024-private-team-agent-state-single-steward.md) | `AT-B03`: the before/after visibility test of 8.6.3; require the §8 reviewer at commit; when the steward authors, deny self-approval, allow only the eligible team admin substitute and wait if absent; publish v4→v5 with `expected_version=4`, reject stale replay; `TP-AC-05` no caller context reaches another caller | G2 |
| B04 | ACL revocation did not reach copies | [8.4](08-memory-and-knowledge.md#84-acl-model-and-derived-data-closes-b04) | [0024](../adr/0024-private-team-agent-state-single-steward.md) | `AT-B04` = `TP-AC-02`, `TP-AC-03`: summaries carry the intersection of source ACLs; after group removal the derived items are invisible, also after sleep/restore; publish unchanged while all qualify, revoke only the source group or disconnect the source: no search hits, recall or export even with warm cache and pre-revocation backup restore; issue links before revocation and deny first GET, retry and range before expiry (zero bytes); eligible control succeeds; preserve the original citation URI without redirecting to another version; require the mixed snapshot case below | G2 |
| B05 | terminal boundary undefined at file level | [6.3](06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05) | [0025](../adr/0025-terminal-file-boundary.md) | `AT-B05`: the terminal cannot read or write the agent's configuration, secrets or other users' paths; symbolic link and path escape attempts are refused | G2 |
| B06 | no safe leader switch | [4.11](04-planes-and-contracts.md#411-hub-leadership-and-sessions), [4.12](04-planes-and-contracts.md#412-epoch-checked-mutations), [4.13](04-planes-and-contracts.md#413-operation-keys), [4.14](04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome) | [0026](../adr/0026-hub-leadership-sessions-epoch.md) | `AT-B06` = `TP-Q-06`: 50 kills and freezes of the leader under load; zero independent duplicate dispatches or effects; stale epochs fenced; require the retry matrix below | G2 |
| B07 | a fast job could finish before its checkpoint | [10.14](10-models-and-compute.md#1014-job--checkpoint-join-b07) | [0027](../adr/0027-job-checkpoint-join-one-database.md) | `AT-B07`: a job that completes in under 100 ms is joined to its `pending_job` checkpoint in 1,000 runs with one authorized continuation each; revoke before join and require zero even on redelivery. Separately, for a finalized inline result lose a terminal poll reply after commit, retry checkpoint creation and deliver the late poll: one transcript result, no continuation, no resubmit or hang; `TP-Q-05` zero lost jobs when the database breaks between insert and commit | G2 |
| B08 | two different guarantees for the workspace | [6.6](06-hermes-lifecycle.md#66-snapshots-two-archives-one-manifest-generations-closes-b08) | [0028](../adr/0028-workspace-snapshots-two-archives.md) | `AT-B08`: kill the pod during upload; the head pointer stays at the previous generation and both archives of the head verify | G2 |
| B09 | backup did not cover the topology | [13.6](13-operations-and-recovery.md#136-backup-topology-closes-b09), [13.9](13-operations-and-recovery.md#139-isolated-restore-drill) | [0029](../adr/0029-backup-and-restore-topology.md) | `AT-B09`: isolated drill with injected forget and revocation after the restore point (`DR-JR-01`, `DR-JR-02`); version recovery and purge cases below; zero real sends; RPO and RTO measured | G2 |
| B10 | the hard quota disappeared without the gateway | [10.8.1](10-models-and-compute.md#1081-mandatory-in-the-company-profile-b10) | [0030](../adr/0030-model-endpoints-gateway-no-default.md) | `AT-B10`: company profile without the gateway does not install; a request that cannot be reserved is not sent; `TP-IN-01`, `TP-IN-02` | G2 |
| B11 | cluster size did not fit its own requests | [14.3](14-performance-and-quality.md#143-per-dimension-capacity-of-the-agent-pool), [14.4](14-performance-and-quality.md#144-burst-after-morning-login-and-schedules), [14.5](14-performance-and-quality.md#145-price-by-node-hours) | [0031](../adr/0031-capacity-sizing.md) | `AT-B11`: the calculator reproduces the worked example (≥ 7–11 agent nodes for 100–170 active pods; ≥ 63 nodes always-on); `TP-SC-03`…`05` meet the SLOs on the stand it sized; the capacity report uses pilot measurements (`TP-SC-01`) | G4 |
| B12 | clean install depended on services not yet installed | [12.4](12-installation.md#124-cluster-admin-step-once-before-the-install), [12.6](12-installation.md#126-preflight-external-before-install), [12.7](12-installation.md#127-postflight-in-cluster-after-install), [12.14](12-installation.md#1214-test-on-a-clean-namespace-without-cluster-admin) | [0032](../adr/0032-install-checks-split-oidc-default.md) | `AT-B12` = IS-01, IS-06, IS-07: clean namespace install without cluster-admin; no in-cluster check in preflight; identical CLI and Helm reports; IS-02 checks bundled probes after provisioning and rejects split hub/Oban databases; require the role and version probes below | G3 |
| B13 | pilot without cutover risked double sending | [15.3](15-pilot-and-rollout.md#153-inventory)–[15.7](15-pilot-and-rollout.md#157-stop-and-rollback) | [0033](../adr/0033-pilot-cutover-and-rollback.md) | `AT-B13`: all acceptance items of [15.11](15-pilot-and-rollout.md#1511-acceptance): rehearsal with zero egress, double-replayed events answered once, no interval with two senders, rollback rehearsed with a complete performed-action list | G3 |
| B14 | approval scope ambiguous | [5.9](05-identity-and-security.md#59-approvals), [5.10](05-identity-and-security.md#510-managed-grants-always) | [0034](../adr/0034-approval-card-and-scopes.md) | `AT-B14`: the same card in web and Mattermost; `TP-AC-06` a changed argument gives `approval_stale`; `always` only as a managed grant with a second person; approval is never task acceptance; supersede pending v1 with changed SQL v2, replay both old buttons: `approval_stale`, zero executions; only one current answer wins; repeat the retry matrix below on both surfaces | G3 |
| B15 | no verifiable borrowing boundary | [3.1](03-components.md#31-provenance-modes), [3.2](03-components.md#32-full-provenance-table), [3.5](03-components.md#35-licence-policy-and-supply-chain) | [0035](../adr/0035-provenance-modes.md) | `AT-B15`: §3.2.1 bidirectional inventory and deletion controls pass; every component row has mode, source and licence; CI similarity and header checks pass on idea-derived modules; clean build without closed packages; NOTICE matches the SBOM (16.5.1) | G0 text; G1 build |

**AT-B04 — mixed snapshot.** Save an ordinary session and one with a protected team source
in the same signed generation, with distinct canaries in history, summary and derived files.
Revoke only that source before wake. Capture the transfer at the pod boundary, including init
containers, staging and retries. Require the ordinary session to resume, no denied session or
derivative, zero original archive transfers, zero excluded bytes and an audited exclusion. Verify
that the hub checks the original signature and both digests before filtering. Tamper separately
with the signed view's digests, original manifest digest, generation, exclusions and wake binding;
reject each before use. Revoke between view creation and delivery: recheck current ACLs before
first byte, reject the old handle on GET, range and retry, and regenerate only an authorized view.
Repeat with an unreachable source and unknown provenance: never infer permission. Repeat after
restoring a pre-revocation backup. Verify the allowed control remains usable when separable.

**AT-B06 and AT-B14 — mandatory retry matrix.** Use a recipient with separate counters for
mutation requests and committed effects. Count neither read-only probes nor approval clicks as
sends. Inject a leader change at each cut; unfreeze the old leader and redeliver its job. Fence
both by epoch and logical operation. For these fixtures allow at most one retry; each row starts
with a new operation and one `once` decision, consumed by the first `mutations:authorize`.
An independent duplicate is an extra dispatch outside the authorized retry path (including
changed key, recipient or arguments), not a permitted identical retry. Record approvals,
claims, attempts, received requests, probes and effects separately. Lose a request after claim:
zero receiver requests does not prove pre-send; keep an unsafe unknown held without retry.

| Cut and recipient evidence | Before new approval: sends / effects | Final sends / effects; additional approval |
|---|---|---|
| `authorized`, conclusively before dispatch | 0 / 0 | 1 / 1; one fresh approval and reauthorization |
| Dispatched, reply lost, probe confirms success | 1 / 1 | 1 / 1; no retry or new approval requested |
| Keyed recipient committed, reply lost, probe inconclusive, key still valid | 1 / 1 | 2 / 1; identical key and request; one fresh approval and reauthorization |
| Natural operation committed, reply lost, repeat proven safe by contract | 1 / 1 | 2 / 1; same target and desired state; one fresh approval and reauthorization |
| Unsafe operation committed, reply lost, outcome unknown to hub | 1 / 1 | 1 / 1; `needs_human`, no new approval or retry even with another click |

Treat an uncertain send as `unknown`, never as proven pre-send. Trace reconciliation through
waiting for fresh approval where needed, then a new `mutations:authorize`; never reset or reuse
`consumed`. Denial, timeout, supersession, stale button, changed arguments, principal, target or
operation, revoked rights, expired key guarantee and exhausted retry budget must produce **zero
additional sends**. Repeat with an existing session grant and a managed grant: revalidate each
live grant and authorize every eligible retry, without asking again while it covers the exact
request. Expire or revoke each before retry and require no dispatch. Verify the same accounting
after restore **only after** §13 clearance; before clearance even a new approval permits zero sends. Include PITR before intent, consumption and claim.

**AT-B09 and AT-B12 — storage authority.** Exercise external S3 in preflight and the bundled
store only after provisioning. On a unique test prefix require `PF-S3-01…03`: two distinct
versions, a delete marker, paginated listing, verified older bytes, deletion of both versions and
the marker by ID, and an empty final listing. Deny `GetBucketVersioning`, `ListBucketVersions`,
`GetObjectVersion` and `DeleteObjectVersion` individually and each ordinary action in §11.8 in
turn. Require the exact failing role and action, blocked admission and cleanup evidence. A
successful current-object round trip cannot override these failures. Verify probe isolation,
serving-role denial of historical access, read-only restore, purge denial of content reads and
cross-prefix access, and no non-hub S3 client, including during WAL backup and recovery.

In the isolated drill, exercise actual scoped hub restore and purge identities on disposable
data. Recover the pinned pre-overwrite version, replay deletion, and inspect every version and
marker, not just current GET. Fail a single version deletion: access stays blocked, the drill
fails and no completed erasure is recorded. Repair and rerun to zero residue; an unrelated
control key and the source backup remain unchanged.

Rules for the matrix:

1. A row cannot be marked green by a document review alone; each has at least one automated test,
   except the human parts of B13 (pilot lead decisions) and B15 (owner sign-off), which are
   recorded decisions with evidence. The B11 calculator and B12 report assertions are automated;
   they cannot replace the measured pilot window or the outside installer. B12 candidate checks
   (§16.3 profile table) block G1 and repeat against the actual installation for G3; G5 adds
   independent evidence. A later gate in the matrix never postpones an earlier prerequisite.
   For B13 run all switch and rollback assertions on the isolated copy before G3. Real activation
   and PO-MM-01 follow local G3 and are verified before `live`; failed verification stops the
   switch. Never require an actual live send to authorize its own rehearsal.
2. A change that touches a section listed in the "Closed in" column reruns that row's test even in
   a patch release.
3. When a later review adds a blocker, it gets a row here before it gets a fix.

**Mandatory fault extensions.** AT-B03/05 include §6 warm caller substitution and a disabled
team shell. AT-B06/14 use an independent receiver DB, the §4.14 claim boundary and §9 probe ×
viewer matrix; freeze before/after claim and at receiver commit. Include the PG16 watchdog loss
case. AT-B09 includes DR-JR-01/02, DR-Q-02 and DR-HS-01 (§13): a valid old prefix, missing
intent or gap cannot clear quarantine. AT-B10 retains the maximum on unknown billing even at
rollover. AT-B12 requires candidate monitoring and CNI evidence. AT-B13 tests each §15 stop
independently of ticket creation. AT-B14 races decisions from `pending` only. These are future
product tests, not results of reviewing the text or running local probes.

Race revocation between status and claim (B01), steward replacement during publication (B03),
revocation after the first chunk (B04) and a held descriptor across fencing (B05). Require
no new authorized use or disclosure under stale rights. For B10 race compute and model
sublimits under one §10 root reservation, kill one proxy and disconnect SSE: no new capacity
from an uncertain charge. B13 revives a legacy script after F: S and the switch require proof
of fencing, not elapsed time.

## 16.8 Release report

The release report is generated by the release pipeline and stored with the release. It contains:
the gate table with signers; the blocker matrix with test identifiers, results and commit; the
acceptance results per chapter; the eval results and the gate decision per suite; scale and fault
results with the measured values against [chapter 14](14-performance-and-quality.md#146-service-level-objectives);
the drill report with measured RPO and RTO; the install scenario notes; the SBOM and signature
digests; the vulnerability assessments; and the open items with owners.

Generate these additional individually addressable results from the existing acceptance lists,
not a second pass criterion. Each includes ID, gate, commit, fixture digest, negative control,
observed result and artifact link. Reject an omitted ID (delete I6 and one WS row in CI),
missing evidence, duplicates or a result from a different candidate.

| IDs (expand ranges individually) | Due | Evidence |
|---|---|---|
| Atlas I1–I6 | in §16.2.1 order before G1 | frozen comparisons, interrupted turn ledger, ACL trace, receiver counters, concurrency trace and compatibility drill respectively |
| KL-1, KL-2, KL-3 | I3 denial controls; complete at I6/G1 | §8.12 source change and exact provenance, fresh external client, bounded graph with cycles; revoke against stale index and restored copies |
| BOARD | I5/G1; repeat locally at G2 | §7.10 items 19–22, AT-B02 positive and denied branches, human acceptance, hidden Planner and unchanged root debit |
| WS-01–12 | I5/G1 | §19.8 per-case traces including TZ change, next occurrence and stable operation key, concurrent claims and denied preview |
| AT-ENGINE | G1 | §16.6 image inventory and rejected alternate engine |

## 16.9 Failure modes

| Failure | Effect | Response |
|---|---|---|
| A blocker test is flaky | the row cannot be green | fix the test or the cause; the release waits |
| The outside installer needs help | G5 not passed | fix documentation or installer; rerun the scenario |
| A dependency changes licence | licence scan fails | pin the last allowed version or replace; ADR if a policy change is proposed |
| Signing key lost or exposed | no trusted release | apply emergency revocation (§16.5.3), not scheduled overlap |
| Release published with a defect in a blocker area | installations may be unsafe | patch release; release notes and the admin screen banner state the affected versions |

## 16.10 Acceptance

1. The applicable §16.2 records exist and every gate it claims has a signer and
   report links.
2. The admin screen shows the gate status of the installed release; a release without G2 shows the
   "not for real data" banner.
3. Each row of 16.7 has an automated test identifier present in the acceptance runner, and the
   release report lists its result.
4. Every image and the chart verify with cosign against the published key, online and offline.
5. Every image has SPDX and CycloneDX SBOMs attached as signed attestations; any claimed offline bundle
   contains them.
6. `NOTICE` and `LICENSES/` match the SBOM's licence set; CI fails when they diverge.
7. A clean build from the public repositories without access to private registries succeeds.
8. At G5 all applicable §16.3 scenarios have been completed by an installer outside the core maintainers for the
   current major, with notes in the release report.
9. Upgrade from `R−1` with data and rollback to `R−1` pass for the release candidate.
10. Before G1 verify §16.5.4 against immutable staged documentation and the staged admin link.
    During §16.5 publication verify the public version URL, exact digest and admin link before
    tagging. A 404 or changed page stops publication, not the earlier staging test.

## 16.11 Decision records

- [ADR-0021](../adr/0021-fully-open-source.md) — fully open source; Apache-2.0, no enterprise
  edition.
- [ADR-0022](../adr/0022-background-start-check-and-revocation.md) … [ADR-0030](../adr/0030-model-endpoints-gateway-no-default.md),
  [ADR-0032](../adr/0032-install-checks-split-oidc-default.md),
  [ADR-0034](../adr/0034-approval-card-and-scopes.md), [ADR-0035](../adr/0035-provenance-modes.md) —
  referenced in the blocker matrix.
- [ADR-0031](../adr/0031-capacity-sizing.md) — capacity sizing (B11).
- [ADR-0033](../adr/0033-pilot-cutover-and-rollback.md) — pilot cutover and rollback (B13).
- [ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md) — `kumoren-ui` and the hub release independently;
  the distribution pins a compatible pair.
- [ADR-0038](../adr/0038-module-contracts.md) — module ownership and negative contract fixtures.
