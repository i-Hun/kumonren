# ADR-0045: Sandboxes run in OpenShell, behind our launcher

Status: accepted 2026-12-22, for plain Docker. For Kubernetes see [ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md). Changes the drivers of [ADR-0041](0041-launcher-and-volumes.md), and replaces the socket of [ADR-0025](0025-terminal-file-boundary.md) and the egress proxy of [ADR-0008](0008-code-sandbox.md).

## Context
On 22 December 2026 the owner chose to take suitable parts of OpenClaw Enterprise. Its sandbox is not its own: it runs [OpenShell](https://github.com/ai-openshell/openshell), a separate service in Rust, Apache-2.0. OpenShell starts sandboxes on Docker, Podman and Kubernetes through one gRPC API, closes the network with rules per host, method and path, and puts keys into requests outside the sandbox.

We had a draft of our own: a Docker driver and an HTTP server inside every sandbox. It had no network rules, no keys outside the sandbox and no Kubernetes.

## Decision
- OpenShell runs as its own container and is the only one with the Docker socket. We change nothing in it.
- Our launcher is its only client. It offers start, stop, remove, state and one command, and takes no image, limit, path or network rule from a caller.
- The hub and the engine know only the launcher. Another driver fits behind the same port in `packages/sandbox`.
- A sandbox reaches the hosts that the operator lists, none at first ([ADR-0050](0050-sandbox-egress.md)).
- `/sandbox` is the disk of an agent: it survives a stop and a crash, and goes away with `remove`. A one-time sandbox is one that is removed after its turn.
- A lost sandbox comes back at the next start, without a person. In OpenClaw Enterprise it does not.
- Telemetry of OpenShell is switched off.
- OpenShell takes names of 19 characters at most. A longer one goes there as a hash, with the whole name in a label.
- We write the few protobuf messages by hand, about 130 lines. The Gleam packages for it either only read or do not build, and generated Elixir would break the limit of [ADR-0044](0044-gleam-core-elixir-packages.md). gRPC itself is `grpcbox`.

## Alternatives
- **Finish our own drivers.** Fewer moving parts and no foreign release cycle, but we would write and guard network rules, key injection and a Kubernetes driver ourselves.
- **Call the OpenShell command line.** No protocol code, but one more binary in our image and its text to parse.
- **Let the hub talk to OpenShell.** One service less, but a break-in into the hub could then start any image.

## Consequences
- Needs Docker 28 or newer and Linux 6.2 or newer with Landlock. Without it a sandbox does not start.
- OpenShell is at 0.1. We pin its version, and the check with real sandboxes in CI runs before every change of it.
- Its port is open to programs on the same computer, on `127.0.0.1` only, because the supervisor of a sandbox uses the network of the host. So OpenShell asks for a client certificate, and only the launcher has one. The certificates are made at the first start and stay in `/var/lib/kumonren-openshell/tls`.
- The gateway keeps its list of sandboxes in SQLite on the host, in `/var/lib/kumonren-openshell`. Backups must include it.
- The root file system of the container is not read-only: OpenShell 0.1.11 has no setting for it. Landlock gives the same to a command: the kernel refuses every write outside `/sandbox` and `/tmp`, and without Landlock the sandbox does not start. `deploy/sandbox-smoke.sh` tries to write everywhere to prove it.
- OpenShell 0.1.11 limits memory, processors and processes, but not disk: `/sandbox` and `/tmp` can fill the disk of the computer.
