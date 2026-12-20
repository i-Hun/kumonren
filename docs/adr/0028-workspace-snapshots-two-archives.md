# ADR-0028: Workspace snapshots — two archives, one manifest, generations

Status: accepted (20 December 2026).

Closes review **B08**: two archives with generations and one manifest; the head pointer is
published only after both digests are verified; inputs and artifacts are saved explicitly before a
job submit or any durability promise; the UI shows unsaved state; no deduplication or lazy restore
is counted in v1 sizing. Specification:
[06-hermes-lifecycle.md §6.6](../spec/06-hermes-lifecycle.md#66-snapshots-two-archives-one-manifest-generations-closes-b08).

## Context

Agent pods sleep when idle and have no persistent volume in v1
([ADR-0001](0001-control-plane-and-runtime-boundary.md)); everything that must survive sleep is
uploaded to the object store. [ADR-0019](0019-review-items-and-v1-guards.md) already split the
workspace into `KUMOREN_HOME`, saved at every turn end, and the rest of the workspace, saved on
sleep and explicit save. The review found that this split was described as one "snapshot" with one
guarantee, which is false:

- the `home` part is consistent at every turn end, but the `work` part may be minutes or hours
  older; a restore can combine a new `home` with an old `work`;
- the two parts were uploaded and published independently, so a crash between them could leave a
  pointer to a half-written state;
- the agent could say "saved" or submit a job against files that existed only in the pod;
- sizing assumed deduplication and lazy restore that v1 does not implement.

## Decision

1. **Two archives.** `home` = `KUMOREN_HOME` minus trusted configuration, forbidden extension paths
   and local SQLite cache files
   ([ADR-0025](0025-terminal-file-boundary.md)), written at every turn end (including a pause at a
   checkpoint), on sleep and on explicit save. `work` = `/work` minus ignore patterns, written on
   sleep, on explicit save, before a job submit that uses workspace inputs, and on reset. Both are
   zstd-compressed tar streams at immutable object keys containing the generation and SHA-256.
2. **One manifest per generation.** Every commit creates a manifest with a strictly increasing
   `generation` naming exactly one `home` and one `work` archive with their digests, sizes and the
   generation in which each was written, plus `parent_generation`, `reason`, `work_dirty` (unsaved
   state of `/work`), runtime release and engine version, `home_format`, the turn or checkpoint it closes,
   and the hub epoch. A turn-end commit references a new `home` and the previous `work`.
3. **Publish after verification.** The hub moves the head pointer only after it has verified both
   archives named by the manifest (store checksum and size, or a read-through check when the store
   returns no checksum), in one transaction with an epoch check and a compare-and-set on
   `parent_generation`. Before that, the turn end is not acknowledged and the pod is not deleted.
   Uploaded but uncommitted archives are garbage after 24 hours.
4. **Explicit save before promises.** [§6.6.5](../spec/06-hermes-lifecycle.md#665-durability-promises)
   owns the input contract. A bare archive digest never substitutes for a committed `job_input`
   generation. Pin its manifest and referenced inputs against collection while needed. Deliver
   only authorized declared paths. `workspace.save` must return the committed generation before
   promising durability; [§7.6.3](../spec/07-team-agents-and-tasks.md#763-task-workspace-and-artifacts)
   binds personal task results to that save.
5. **Unsaved state is visible.** At every turn end the runtime computes `work_dirty` (`clean`,
   `dirty` with file count and bytes, or `unknown` when the 2 s walk budget is exceeded). The home
   screen, chat header and agents list distinguish the last committed generation from current
   changes. `unknown` neither undoes that receipt nor proves the live tree clean. After pod
   loss report only known losses and label any uncertainty.
6. **Restore is linear.** Restoring an older generation creates a new generation referencing the
   old archives (`reason: restore_point`). Restoring never rolls back memory banks or the hub
   conversation record.
7. **Filter before pod transfer (AT-B04).** Only the hub reads originals. Its trusted filter
   verifies the signed source manifest against the committed agent and generation, both archive
   digests, sizes, formats, entry safety and source provenance. Reject invalid integrity or
   unclassifiable data; a missing ACL or unavailable source never grants access. Check the
   intersection of current source rights for every session, file and derivative. Exclude whole
   mixed units when they cannot be separated. Rebuild clean archives from allowed entries only;
   never forward an original archive, raw database, object URL or service credential to a pod.
   Audit excluded identifiers and reasons without content.

   Sign a distinct restore view binding agent, principal, wake, epoch, source manifest digest,
   committed generation, both component generations, allowed provenance, exclusion-set digest,
   filtered digests and sizes, and expiry. Keep the exclusion record in the hub. Recheck current
   ACLs at delivery, including reopens and range requests. Invalidate stale views on change;
   stop delivery and rebuild or deny. An old handle is never authority. The init container
   checks signature, binding, freshness and filtered digests before unpacking. This applies to
   every wake and historical restore; the view cannot replace the committed head.
8. **Sizing.** v1 sizing and the wake SLO include full hub reads, filtering, transfer and unpack of both
   permitted archives at every wake. Deduplication, block-level incremental archives and lazy restore are later
   optimisations and are not counted in capacity or cost.

## Rejected alternatives

- **One archive of the whole workspace at every turn end.** Simple and consistent, but uploading
  gigabytes after every turn is not affordable in time or storage; turns would end late.
- **Two independent pointers.** Allows a combination of `home` and `work` that never existed and a
  pointer to an archive that failed verification.
- **Persistent volume per agent.** Removes uploads but binds agents to nodes or zones, costs
  storage for sleeping agents and complicates backup; kept as a later option behind the same
  manifest contract.
- **Content-addressed chunk store with deduplication (restic- or casync-style) in v1.** Saves
  storage and time but adds a garbage-collection and integrity subsystem; not justified before
  measurements.
- **Lazy restore (mount on demand).** Shortens wake but makes every later file access a network
  dependency and hides restore failures inside turns.

## Consequences

- Turn end costs one `home` upload (bounded by `workspace.home_max_bytes`); a turn over the limit
  ends with `home_too_large` and keeps the previous head. Preserve work during home recovery (§6); resetting work cannot shrink home.
- Sleep costs one `work` upload; an object-store outage at sleep keeps the pod (`save_failed`)
  rather than losing data, which consumes capacity until resolved.
- Work done in `/work` between turn end and sleep can be lost on pod failure; this is a stated
  property, shown to the user, not a defect.
- The manifest table and the head pointer are part of the hub database and of its backup
  ([chapter 13](../spec/13-operations-and-recovery.md)); archive keys are immutable, so backup of
  the object store is by object versions.

## Verification

- Every acknowledged ordinary turn end creates a new generation with a new `home` archive and the unchanged `work`
  reference; the pointer moves only after both digests are verified (fault injection: corrupt one
  archive after upload → commit refused, previous head kept).
- Killing the pod between turn end and sleep loses only `/work` changes since the last `work`
  archive; verify the UI distinguishes proven loss from unknown changes.
- A job with workspace inputs is never submitted without a committed `job_input` generation.
  Reject a bare digest; rotate past normal retention before dispatch and verify exact pinned
  bytes only. Crash after the first upload: no head advance; reclaim the uncommitted orphan.
- With the object store unavailable at sleep, the pod is kept and the agent shows `save_failed`.
- A race of a restore-point action and a turn-end commit ends with one `generation_conflict` and a
  linear history.
- AT-B04: restore an ordinary session beside a revoked one. Only the ordinary session reaches
  the pod; verify zero forbidden bytes at ingress and an exclusion audit event. Reuse an old
  handle, disable the ACL source, substitute a generation or alter the exclusions or payload:
  no protected data is released and no invalid view is mounted.
- Run the [§14 wake test](../spec/14-performance-and-quality.md) with full restore. Record
  actual compressed bytes, shared bandwidth, filtering and unpack times. Repeat with a
  throttled 1 Gbit/s link as a negative control; report misses, never extrapolate a pass
  from warm cache or a smaller workspace.
