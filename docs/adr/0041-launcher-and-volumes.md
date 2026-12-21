# ADR-0041: Launcher with Kubernetes and Docker drivers, a disk per personal agent

Status: proposed. Would replace the two archives of [ADR-0028](0028-workspace-snapshots-two-archives.md), item 9 of [ADR-0019](0019-review-items-and-v1-guards.md) and the ban on per-user volumes in [ADR-0001](0001-control-plane-and-runtime-boundary.md), and extend [ADR-0003](0003-two-deployment-modes.md) and [ADR-0008](0008-code-sandbox.md).

## Context
The owner wants Kubernetes and plain Docker, with JupyterHub as the model. ADR-0003 has only a rootless Podman driver for one computer, so with plain Docker an agent has nowhere to run commands. Without volumes, state is saved as two archives with generations and a manifest.

## Decision
- A separate launcher with start, stop and status, and two drivers: `kubernetes` and `docker`. Podman may come later behind the same port.
- Only the launcher reaches the Kubernetes API or the Docker socket. It starts approved images with fixed limits and no host mounts.
- `/work` of a personal agent is a volume: a PersistentVolumeClaim or a Docker volume. It survives a stop.
- The engine keeps no state. History, checkpoints and memory belong to the hub, so the `home` archive disappears.
- Team agents use a one-time sandbox without shared files or secrets.

## Alternatives
- **Two archives in object storage.** No limit on attached disks and easy moves between nodes, but a complex commit protocol, and unsaved work is lost when a pod dies.
- **Docker socket in the hub, as in the JupyterHub example.** Simpler, but a break-in into the hub would own the machine.

## Consequences
- A Kubernetes node attaches a limited number of disks. Count it for 100–170 active agents before the pilot.
- Volumes need their own backup.
- Both drivers pass the same tests.
