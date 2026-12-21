# 16. Acceptance and release

**Storage gate.** Reject a serving policy limited to `artifacts/`. With §11.8 minimum rights a
job's log, digest object and result read through the hub; ungranted reads and writes outside
allowed prefixes are denied.

**Mandatory gates.** [WS-01–WS-12](19-workspace.md); [ADR-0038](../adr/0038-module-contracts.md)
negative boundary fixtures and adapter substitution in CI; [MemoryPort](08-memory-and-knowledge.md)
with and without optional capabilities. BOARD, KL-1..3 (old-index revocation) and Atlas I1–I6 are
gate evidence: a missing private Planner, stale index answer or unrepeatable run fails.

## 16.1 Building blocks and provenance

See [§3.2](03-components.md#32-full-provenance-table). The hub verifies DSSE with pinned OTP crypto (I07),
not cosign; a missing I07 SBOM or NOTICE entry is rejected ([§9.6](09-registry-skills-mcp.md#96-signing)).

## 16.2 Gates

Each gate is a signed decision with a report; a failed gate blocks all later ones.

| Gate | Allows | Requires | Signer |
|---|---|---|---|
| G0 `text-acceptance` | implementation | frozen synthetic pair, timed manual baseline, signed I1 thresholds; AT-B15 text with deletion controls; chapter acceptance lists; §16.3 profile selection; no unresolved contract conflict | project owner |
| G1 `release-candidate` | signed pre-release | G0; §3.7 measured pass; B15 build checks; applicable §16.6 tests green on synthetic inputs; §16.5 kit | release manager |
| G2 `real-data` | real users and data | G1, B01–B10 | project owner + installer's security contact |
| G3 `pilot-cutover` | pilot switch ([§15](15-pilot-and-rollout.md)) | G2, B12–B14 | pilot lead |
| G4 `expansion` | hardware, waves | G3, B11 with pilot-measured capacity report | platform owner |
| G5 `general-availability` | stable | G4; independent §16.3 installs; §16.4 upgrade path | release manager |

- G0 attaches a linted contract register; an unresolved discrepancy blocks signature.
- Global decisions: `release/<version>/gates.yaml`. G2/G3: the customer's append-only
  `installations/<id>/<generation>/<release_digest>/gates.yaml`, verified against pinned company
  keys; bound to installation, profile, generation, report IDs and config hash; never transferred.
- Waivers (code, reason, expiry, signer) cover only §12 waivable checks, never a gate or mandatory test.
- Without valid G2, real-data admission is blocked ("not for real data"); without G3 cutover is fenced.
- After G0 a signed private `1.0.0-bootstrap.1` is archived; it grants no gate.

### 16.2.1 Build order: compare two Atlas runs

Rows run in order. G0 freezes two reports, expected deltas, citations, one allowed
aggregate, a time-saving target, a cost ceiling per confirmed task and failure limits. Any
unauthorized byte, extra effect, missed delta, invented citation or unexplained debit fails.

| Row (milestone) | Pass | Stop and rollback |
|---|---|---|
| I1 (`0.1.0`) | one user, agent, read tool; cited differences, private draft, audit; no transaction across inference; fresh agent per trial; blind scoring | disable route; keep manual work |
| I2 (`0.2.0`) | SSE cut, Stop, Engine kill, leader change; one answer, one settlement or full hold | freeze retries; back to I1 |
| I3 (`0.3.0`) | denied second user; revocation reaches warm search, links, SSE and restored memory; A/B isolation | close admission; destroy warm pods |
| I4 (`0.4.0`) | one `once` approval, one send; lost reply, revoke, failover, restore; AT-B06/B09/B14 | reconcile manually; never resend |
| I5 (`0.5.0`) | concurrent agents, schedules, Planner, Workspace, Team board; BOARD (§7.10 19–22); WS-01–12 | suspend triggers |
| I6 (`0.6.0`) → G1 | remaining journeys, KL-1–3 (§8.12), §3.7, §16.6, B rows, §18 rollback | no tag; revert pins |
| G2 → G3 | onboarding after signed G2; §15 rehearsal | fence both sides on a §15 stop |
| G4 → G5 | four weeks after G3; repeat sizing, value, faults; G4 before expansion | halt waves; withhold stable |

Cost per **confirmed** task counts all spend and operator time; zero confirmations fails.

## 16.3 Independent install scenarios

An outside installer uses only docs and kit; every help point is fixed before G5.

| ID | Scenario | Pass |
|---|---|---|
| IS-01 | clean namespace, external services, namespace `admin` | [§12.14](12-installation.md#1214-test-on-a-clean-namespace-without-cluster-admin); no help |
| IS-02 | bundled services, Mattermost | `PO-KC-01`, `PO-MM-01`; synthetic Mattermost only |
| IS-03 | HA: two hub replicas, sync standby | [§4.11.5](04-planes-and-contracts.md#4115-failover-sequence) failover |
| IS-04 | air gap, company CA, local mirror | offline cosign; `PO-OUT-01` zero undeclared attempts |
| IS-05 | Compose `trial` | first result ≤ 15 min; trial banner |
| IS-05a | Compose `single-node`, rootless | B05/B12 denials hold |
| IS-06 | Helm only, then `POST /api/v1/admin/checks:run` | report identical to IS-01 |
| IS-06a | unprivileged SA without Job creation, then without probe patch | fails before workloads, naming the missing right |
| IS-07 | §12.14 item 5 negatives | documented error before affected objects |
| IS-08 | restore on a new cluster | [§13.9](13-operations-and-recovery.md#139-isolated-restore-drill) drill; RPO/RTO recorded |

Before G1 and for G5, `standard` (mandatory) runs all but IS-04 from the signed kit (§12.10);
an `offline` claim runs all but IS-05 locally, never touching the internet.

- Unclaimed offline is `not offered`; a new claim needs the full independent run.
- Each major gets an uncoached outside run, never a maintainer's; minor/patch may reuse unchanged
  scenarios with a signed impact comparison.
- §11.9 and `PO-OUT-01` hold; wrong signatures, mixed digests and direct egress are rejected.
- A failed claim blocks the candidate; it is never waived.

## 16.4 Release criteria

### 16.4.1 Versioning

- SemVer; a distribution pins digests in `compatibility.yaml` and the signed manifest (§18.8).
- Upgrade from `R−1` ([§13.3](13-operations-and-recovery.md#133-upgrade)); API v1 breaks are a
  major ([§4.10](04-planes-and-contracts.md#410-versioning-and-compatibility)).
- Missing predecessors: a signed earlier baseline runs real mixed-version upgrade and rollback
  with kept denials. Next major restores the prior major backup. Self-comparison fails.

### 16.4.2 Criteria per release type

Pre-release: G1; stable: G5; local G2/G3 before use.

| Criterion | Patch | Minor | Major |
|---|---|---|---|
| Unit, contract, acceptance, §16.7, licences, kit, `R−1` upgrade and rollback | green | green | green |
| Evals ([§14.8](14-performance-and-quality.md#148-agent-evals-and-regression-gates)) | changed routes | green | green |
| `TP-Q-05`, `TP-Q-06`, `TP-SC-07` | changed areas | green | green |
| `TP-SC-03`…`08` | — | green | green |
| Restore drill | green | green | also on previous major's backup |
| §16.3 installs | candidate set; independent at G5 | same | full independent at G5 |
| Vulnerabilities | no unreviewed critical/high | same | same |
| Release notes | migration notes | same | plus removal list |

Green = two consecutive passes of one commit; a quarantined blocker test blocks release.

### 16.4.3 Vulnerability policy

Critical or high in a shipped image blocks unless a non-author maintainer signs an unreachability
assessment expiring by the next minor. Critical fixes ship as patches to
the current and previous minor.

### 16.4.4 What does not block a release

Open items with an owner and specified interim behaviour (e.g. `TP-SC-09`), listed in release notes.

## 16.5 OSS release kit

Every release publishes the complete standard kit; offline items apply only to the offline claim.

### 16.5.1 Licence and NOTICE

Apache-2.0 `LICENSE` ([ADR-0021](../adr/0021-fully-open-source.md)); `NOTICE` from the SBOM;
`LICENSES/`; SPDX headers enforced in CI; bundled models with licence and digest. No enterprise edition.

### 16.5.2 SBOM

SPDX and CycloneDX per image as signed attestations; §3.5 covers the shipped closure. Each image
manifest lists digests, licences and outbound calls.

### 16.5.3 Signing and provenance

- cosign signs images, chart, SBOM and provenance; the offline bundle has per-file SHA-256
  (`kumoren bundle verify`). `kumoren install` verifies images before creating objects;
  `PO-REL-01` matches running digests to the manifest.
- Keys rotate with two-release overlap; only the pipeline signs, with a hardware-backed key.
- Compromise: revoke without overlap; install, upgrade and rollback need a current trust snapshot
  from a pinned root, so a kit forged with the old key fails.

### 16.5.4 Documentation

Guides, API reference, `SECURITY.md` and release notes are versioned; the admin screen links them.

### 16.5.5 Publication

After G1: images and chart by digest, SBOM, provenance, clean-machine verification, docs, notes,
tag. Any failure stops it.

## 16.6 Test levels

- G1 runs [upstream boundary tests](upstream-boundaries.md) on pinned images. `AT-ENGINE` (G1): one signed Kumoren Engine on BEAM/OTP; no alternate engine, runtime
  hooks, executable skills, plugins or self-update.
- `TP-STK-08`…`12` and `TP-Q-09`…`10` run on the real OTP tree, Oban OSS and PostgreSQL.
- G1 uses synthetic inputs; G4 needs four weeks of `TP-SC-01`; G5 needs all §14.9 results.
- Unit, contract, component and acceptance (`kumoren-acceptance`) per change or RC; fault and
  scale per minor/major; evals on runtime, route or skill change; drill per candidate.

## 16.7 End-to-end acceptance matrix (B01–B15)

| Row | Test and pass | Gate |
|---|---|---|
| B01 (§5.6–5.8, ADR-0022) | `AT-B01`: disabled user, no background start after §5.7.2 bound; service agent `suspended`; `adapter_does_not_detect_disable` | G2 |
| B02 (§7.4, ADR-0023) | `AT-B02`: A→B→C keeps the root payer and one reservation; depth limits; audited chain; B's Planner invisible; no contract, no start or debit | G2 |
| B03 (§8.5, ADR-0024) | `AT-B03`: §8.6.3 test; no steward self-approval; v4→v5 with `expected_version=4`, stale replay rejected; `TP-AC-05` | G2 |
| B04 (§8.4) | `AT-B04` = `TP-AC-02`, `TP-AC-03`; revoked items vanish, also after restore; mixed snapshot | G2 |
| B05 (§6.3, ADR-0025) | `AT-B05`: terminal cannot reach configuration, secrets or others' paths; link escapes refused | G2 |
| B06 (§4.11–4.14, ADR-0026) | `AT-B06` = `TP-Q-06`: 50 leader kills; zero independent duplicates; stale epochs fenced; retry matrix | G2 |
| B07 (§10.14, ADR-0027) | `AT-B07`: < 100 ms jobs joined in 1,000 runs, one continuation each; `TP-Q-05` | G2 |
| B08 (§6.6, ADR-0028) | `AT-B08`: kill during upload; head stays, both archives verify | G2 |
| B09 (§13.6, ADR-0029) | `AT-B09`: drill with `DR-JR-01`, `DR-JR-02`; storage cases below; zero sends; RPO/RTO measured | G2 |
| B10 (§10.8.1, ADR-0030) | `AT-B10`: no gateway, no company install; unreservable request not sent; `TP-IN-01`, `TP-IN-02` | G2 |
| B11 (§14.3–14.5, ADR-0031) | `AT-B11`: calculator gives 7–11 nodes and ≥ 63 always-on; `TP-SC-03`…`05` meet SLOs; uses `TP-SC-01` | G4 |
| B12 (§12.4–12.14, ADR-0032) | `AT-B12` = IS-01, IS-06, IS-07; IS-02 rejects split hub/Oban databases | G3 |
| B13 (§15.3–15.7, ADR-0033) | `AT-B13`: all [§15.11](15-pilot-and-rollout.md#1511-acceptance) items | G3 |
| B14 (§5.9–5.10, ADR-0034) | `AT-B14`: one card on web and Mattermost; `TP-AC-06` `approval_stale`; `always` only as managed grant; retry matrix | G3 |
| B15 (§3.1–3.5, ADR-0035) | `AT-B15`: §3.2.1 inventory and deletion controls; headers; clean build; NOTICE = SBOM | G0 text; G1 build |

**AT-B04 mixed snapshot.** Revoke one session's source before wake: the other resumes; zero
denied bytes reach the pod; tampering or unknown provenance is rejected.

**AT-B06/AT-B14 retry matrix.** One `once` decision per operation; at most one retry.

| Cut | Before new approval | Final; approval |
|---|---|---|
| `authorized`, before dispatch | 0 / 0 | 1 / 1; fresh |
| reply lost, probe confirms | 1 / 1 | 1 / 1; none |
| keyed commit, probe inconclusive | 1 / 1 | 2 / 1; same key, fresh |
| natural op, repeat safe | 1 / 1 | 2 / 1; fresh |
| unsafe op, unknown | 1 / 1 | 1 / 1; `needs_human` |

Values are sends / effects. Denial, timeout, stale button, changed arguments or revocation add
zero sends; restore needs §13 clearance.

**AT-B09/AT-B12 storage.** `PF-S3-01…03` prove versions and deletion by ID; each denied action
blocks admission; a failed version deletion keeps access blocked.

**Fault extensions.** AT-B03/05: warm caller substitution, disabled team shell. AT-B06/14:
independent receiver DB, freezes around the §4.14 claim and receiver commit, PG16 watchdog loss. AT-B09: DR-JR-01/02, DR-Q-02, DR-HS-01; no gap clears quarantine. AT-B10 keeps the
maximum on unknown billing. AT-B12: monitoring and CNI evidence. AT-B13 tests each §15 stop.
AT-B14 races from `pending` only. Races in B01, B03–B05, B10 and B13 give no use under stale
rights; B13 switches only on fencing proof.

Rules: every row has an automated test (except B13 decisions, B15 sign-off); touching a cited
section reruns it; a new blocker gets a row before a fix.

## 16.8 Release report

Per release: gates, matrix results, evals, SLOs, drill RPO/RTO, digests, open items. Atlas I1–I6, KL-1–3, BOARD, WS-01–12 and AT-ENGINE each have an addressed result; an omitted
ID (CI deletes I6 and one WS row), duplicate or foreign-candidate result is rejected. Evidence:
Atlas comparisons and traces; KL §8.12 provenance and stale-index revocation; BOARD with hidden
Planner; WS §19.8 traces; AT-ENGINE image inventory.

## 16.9 Failure modes

Flaky blocker test: release waits. Installer help: fix, rerun. Licence change: pin or replace.
Key loss: emergency revocation.

## 16.10 Acceptance

1. Each claimed gate has a signer and report links.
2. The admin screen shows gate status; without G2 it shows "not for real data".
3. Every §16.7 row has a runner test id with its result in the release report.
4. Images and chart verify with cosign online and offline.
5. Images carry signed SPDX and CycloneDX SBOMs; offline bundles include them.
6. `NOTICE` and `LICENSES/` match the SBOM; CI fails on divergence.
7. A clean build from public repositories succeeds.
8. At G5 an outside installer completed all applicable §16.3 scenarios for the major.
9. Upgrade from and rollback to `R−1` pass with data.
10. Docs links verify when staged and before tagging.

## 16.11 Decision records

ADR-0021, ADR-0022…0035, ADR-0036, ADR-0038.
