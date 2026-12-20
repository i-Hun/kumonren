# ADR-0032: Install checks split, OIDC default

> Post-probe amendment to `5d6d9df`: §16.3 owns delivery profiles; §12 adds independent recovery proof, collector and network evidence before admission.

Status: accepted (20 December 2026).

Closes review **B12**: a clean install no longer depends on services that are not installed yet.
External checks run before the install (preflight), in-cluster checks run after it (postflight),
both repeat on every upgrade; the company's OIDC IdP is the default and the bundled Keycloak is an
option; CloudNativePG needs its operator and CRDs from a separate cluster-admin step; StorageClass
and RuntimeClass are passed as names and proven by probe objects; the CLI and Helm run one scenario
with the same readiness gate; the reference test is a clean namespace without cluster-admin.
Specification: [12-installation.md](../spec/12-installation.md). Amends
[ADR-0011](0011-install-helm-without-operator.md).

## Context

[ADR-0011](0011-install-helm-without-operator.md) chose an umbrella Helm chart, a preflight that is
a mode of the hub release, a namespace-scoped Role and no CRDs. The review found four defects in
how that decision was written down:

- the pre-install check was supposed to verify a live Keycloak, but the Keycloak in question is part
  of the same release and does not exist when a `pre-install` hook runs;
- a namespace-scoped Role cannot read cluster-scoped `StorageClass` and `RuntimeClass` objects, so a
  preflight that "lists available classes" cannot work without cluster rights;
- the optional bundled CloudNativePG database needs an operator and CRDs, which a namespace-scoped
  chart cannot install;
- the CLI path and the Helm path were described separately and could drift, so "installed with
  Helm" and "installed with the CLI" might mean different readiness.

Owner decision 3 also fixed the identity default: the company's OIDC IdP is the default, and the
bundled Keycloak is an option. Chapter 5 added a hard requirement: the `oidc_refresh` adapter of
`IdpStatus` is only correct if disabling a user at the IdP is observable, which must be proven by a
test that actually disables a user ([05-identity-and-security.md](../spec/05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)).

## Decision

1. **Two check families, split by what they depend on.**
   - **Preflight** (`PF-*`) checks things that exist independently of the release: IdP discovery
     and token endpoint, DNS names, model and tool endpoints, CA bundles, the object store
     (access, versioning, historical reads and purge), the database (reachability, extensions, roles, direct
     endpoint, PITR), the KMS, Kubernetes permissions and quotas, and the upgrade path. It runs as
     client checks under the installer followed by a dedicated A2b probe Job (chart hook or
     standalone CLI, [12.6](../spec/12-installation.md#126-preflight-external-before-install)), before any workload of the
     release is created or changed. Apply [12.6](../spec/12-installation.md#126-preflight-external-before-install) per endpoint: bundled targets are `not_applicable`, not waived; test their generated settings in postflight before admission.
   - **Postflight** (`PO-*`) checks objects that only exist after the release: image digests,
     schema versions, leadership, the bundled Keycloak, a probe PVC with the given StorageClass,
     probe pods with the given RuntimeClass, NetworkPolicy enforcement, the agent pod boundary,
     gateways, the compute executor, the backup pipeline, outbound silence, and the `IdpStatus`
     health, status and disable tests. It runs as a `post-install`/`post-upgrade` hook Job or as
     `kumoren postflight`, with the hub's own service account.
2. **The company's OIDC IdP is the default** (`idp.mode: oidc`). The bundled Keycloak
   (`idp.mode: keycloak`) is an option for companies without an IdP and for the trial profile. It
   is checked only by postflight `PO-KC-01`, never by preflight.
3. **Class names are values verified by probes.** The operator passes `storage.className`,
   `runtime.runtimeClassName` and `compute.runtimeClassName`. Nothing in the install lists
   cluster-scoped objects. Postflight `PO-STOR-01` binds a probe PVC and performs I/O; `PO-RTC-01`
   starts a probe pod per RuntimeClass and runs a sandbox self-test.
4. **CloudNativePG is a prerequisite, not part of the chart.** With `database.mode: cloudnativepg`,
   the cluster administrator installs the operator and its CRDs and grants namespace verbs on its
   resources in the printed cluster-admin step (item A6). Preflight `PF-DB-06` verifies API discovery
   and a server-side dry run. The default remains `database.mode: external`.
5. **One scenario, one gate.** `kumoren install` and `helm upgrade --install` run the same Jobs from
   the same image digest with the same check list and write the same report. The gate is in the
   hub: users are admitted and agent wakes enabled only when the latest postflight for the running
   release digest **and the hash of the effective install configuration** (values, issuer, adapter
   settings) passed; a change to either invalidates the pass until a new postflight succeeds.
   Installing with `--no-hooks` leaves the hub in `awaiting_checks` until
   the installer repeats the client check and Helm with hooks enabled.
6. **The `IdpStatus` disable test is mandatory.** Postflight `PO-IDP-02` disables a test principal
   (through the admin API or by asking the admin), polls `status()` and requires `disabled` or
   `not_found` before `idp.status.disableTest.timeoutS`. Failure is the install error
   `adapter_does_not_detect_disable`; background work stays disabled until the test passes or a
   different adapter is configured.
7. **Repeated on upgrade.** Every preflight and postflight check runs on every upgrade and on
   rollback. The disable test repeats when the adapter, issuer or webhook URL changes, or when its
   last pass is older than `idp.status.disableTest.maxAgeDays`.
8. **One catalogue of codes.** Every failure maps to a stable code with cause and fix in
   [12-installation.md](../spec/12-installation.md#1211-install-error-catalogue). The CLI, the
   report JSON and the admin screen show the same code and fix text. Waivers are only possible for
   checks marked waivable; each waiver has a reason and an expiry and is audited.
9. **Reference test.** CI installs the chart into a fresh namespace with an identity that has only
   the cluster-admin step's `RoleBinding`, against an external OIDC IdP, an external PostgreSQL and an
   external S3. Every preflight and postflight check must pass without any cluster-scoped read.

10. **Versioning probe (`PF-S3-02`).** The installer invokes hub probe mode (ADR-0029), the
    only S3 client in the check. Use an isolated run prefix. Check versioning, write two
    distinct payloads under one key, list both version IDs (`ListBucketVersions`), verify
    the current bytes and fetch the first by ID (`GetObjectVersion`). Delete both by ID
    (`DeleteObjectVersion`), remove any test delete markers and relist all pages to prove
    nothing remains. Report the exact denied action or failed integrity/cleanup step and
    block admission on failure. A successful ordinary PUT/GET/DELETE is insufficient.
    Repeat against bundled storage at postflight where applicable.

## Rejected alternatives

- **Pre-install check of a live bundled Keycloak.** Impossible: the object does not exist yet.
  Running Keycloak in a separate earlier release would turn one install into two releases with an
  ordering problem and still not cover the company IdP case.
- **ClusterRole for reading StorageClass and RuntimeClass.** Contradicts ADR-0011 and is the kind
  of approval that delays installs for weeks. Reading a class also proves less than a probe: a
  class can exist and still fail to bind or to start a sandbox.
- **Bundling the CloudNativePG operator in the chart.** CRDs are cluster-scoped, Helm's CRD
  handling does not upgrade them, and the operator would watch the whole cluster.
- **Keycloak as the default IdP.** A second user directory next to the company's; group sync and
  disable latency would depend on our configuration; owner decision 3.
- **Separate CLI-only checks.** Two code paths drift; the gate in the hub makes the front end
  irrelevant.

## Consequences

- An install has three visible stages for the operator: cluster-admin step, install with preflight,
  postflight with the gate. The admin screen ([12-installation.md](../spec/12-installation.md#1212-screen-20-install-and-settings))
  shows them.
- A company whose IdP keeps issuing refresh tokens for disabled users cannot use the `oidc_refresh`
  adapter for background work. It must configure `keycloak_admin` or `http_webhook`, or run without
  background work.
- A misconfigured StorageClass or RuntimeClass is found at install, not at the first agent wake.
- Upgrades take longer by the duration of the checks (budget `checks.timeoutSeconds`, default 600 s).

## Verification

- The reference test of decision 9 passes in CI for every release candidate.
- A chart lint fails if the chart contains a CRD, ClusterRole, ClusterRoleBinding, StorageClass or
  RuntimeClass.
- An upgrade from `R−1` lists every preflight and postflight code in its report.
- With an IdP stub that keeps refresh tokens valid after disable, postflight fails with
  `adapter_does_not_detect_disable` and `background.enabled` stays `false`.
- `kumoren install` and `helm upgrade --install` on the same values produce reports with identical
  check lists and results.
