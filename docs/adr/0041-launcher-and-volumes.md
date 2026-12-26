# ADR-0041: Launcher with Kubernetes and Docker drivers, a disk per personal agent

Status: accepted 2026-12-23. Replaces the two archives of [ADR-0028](0028-workspace-snapshots-two-archives.md), item 9 of [ADR-0019](0019-review-items-and-v1-guards.md) and the ban on per-user volumes in [ADR-0001](0001-control-plane-and-runtime-boundary.md), and extends [ADR-0003](0003-two-deployment-modes.md) and [ADR-0008](0008-code-sandbox.md). The drivers are those of [ADR-0045](0045-openshell-sandbox.md) and [ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md).

## Context
The owner wants Kubernetes and plain Docker, with JupyterHub as the model. ADR-0003 has only a rootless Podman driver for one computer, so with plain Docker an agent has nowhere to run commands. Without volumes, state is saved as two archives with generations and a manifest.

## Decision
- A separate launcher with start, stop and status, and two drivers: `kubernetes` and `docker`. Podman may come later behind the same port.
- Only the launcher reaches the Kubernetes API or the Docker socket. It starts approved images with fixed limits and no host mounts.
- `/sandbox` of a personal agent is a volume: a PersistentVolumeClaim or a Docker volume. It survives a stop and a crash. Only `remove` deletes it, and only the token of the launcher may ask for that, not the key of a turn.
- The launcher stops a sandbox that nobody has used for a set time. It counts the commands that it runs, and a stop and a command exclude each other. A command whose end it does not know counts until its limit; so does everything that ran before a restart of the launcher. A program that a command left behind does not count and ends with the stop.
- The engine keeps no state. History, checkpoints and memory belong to the hub, so the `home` archive disappears.
- Team agents use a one-time sandbox without shared files or secrets.

## Turn access and recovery

A sandbox key alone grants nothing. Before driver access the launcher sends
the signed turn token to the hub at `KUMONREN_HUB_URL`. The hub checks the
live claim and records each operation separately. Commands can overlap;
Stop can interrupt them. Another session waits until every operation ends,
even after lease expiry, turn completion or launcher restart. An idle timeout
is not proof of completion. Administrator access remains independent.

If the answer to an admission is lost, the launcher spares the driver and
asks to withdraw it, for up to five minutes. The hub closes it and
refuses a late admission.

If a launcher dies or loses an outcome, inspect `sessions.sandbox_operation`
for rows with no `finished_at`. Fence all old launcher instances, drain pending
driver requests and verify the sandbox is stopped. Only then POST
`{"operation_id":"…"}` for each verified row to
`/internal/v1/sandbox-operations/finish` with `Authorization: Bearer <LAUNCHER_TOKEN>`.
Never clear an uncertain operation by age. Drain old launchers before upgrading.

## Alternatives
- **Two archives in object storage.** No limit on attached disks and easy moves between nodes, but a complex commit protocol, and unsaved work is lost when a pod dies.
- **Docker socket in the hub, as in the JupyterHub example.** Simpler, but a break-in into the hub would own the machine.

## Disks per node
Only a running sandbox attaches its disk, so count active agents, not accounts. Nodes needed for the disks alone, plus one for the loss of a node:

| Disks a node can attach for agents | 100 active | 170 active |
|---|---|---|
| 16, the [scheduler's default][limits] for Google and Azure disks | 7 + 1 | 11 + 1 |
| 25, [AWS M5, C5, R5, T3][limits] | 4 + 1 | 7 + 1 |
| 59, [vSphere with four paravirtual controllers][vsphere] | 2 + 1 | 3 + 1 |
| 127, [the most on Google][limits] | 1 + 1 | 2 + 1 |

A sandbox also reserves 1 GiB of memory by default: 100 to 170 GiB in all. So the disks are the tighter limit only on a node with more free GiB than free attachments. A node takes 110 pods by default, those of the system included.

The real number of a cluster, from which disks of other services go off:

```sh
kubectl get csinode -o custom-columns='NODE:.metadata.name,DRIVER:.spec.drivers[*].name,DISKS:.spec.drivers[*].allocatable.count'
```

No number means that the driver names no limit. Above the limit the scheduler leaves the pod waiting, and a start answers `not_ready`. Every account keeps its claim, stopped or not, so the quotas for claims and storage count accounts: 2 GiB each by default. Plain Docker has no limit of attachments.

[limits]: https://kubernetes.io/docs/concepts/storage/storage-limits/
[vsphere]: https://docs.vmware.com/en/VMware-vSphere-Container-Storage-Plug-in/2.0/vmware-vsphere-csp-getting-started/GUID-C0350554-F5DB-4C27-9786-720AC0F0B28A.html

## Consequences
- Volumes need their own backup.
- Both drivers pass the same tests.
