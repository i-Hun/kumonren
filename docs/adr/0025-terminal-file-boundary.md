# ADR-0025: Terminal file boundary inside the agent pod

Status: accepted (20 December 2026).

Closes review **B05**: private `HERMES_HOME` and trusted packages only in the `agent` container; the
shared volume carries data only; the `terminal` container cannot write configuration, hooks,
plugins or skills; manifests, permissions and symbolic links are checked on unpack; the control API
is not reachable through the shared loopback. Specification:
[06-hermes-lifecycle.md §6.3–6.4](../spec/06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05).

## Context

[ADR-0008](0008-code-sandbox.md) split the agent pod into an `agent` container (Hermes and
`kumoren-runtime`) and a `terminal` container that runs commands produced by the model. The
earlier text said that "both containers mount the workspace". The review found that this sentence
does not define a boundary:

- If `HERMES_HOME` is part of the shared workspace, the `terminal` container can rewrite
  `config.yaml`, drop a plugin or hook, or edit a skill script that Hermes later loads with the
  agent's credentials. A prompt-injected command then becomes persistent code execution in the
  trusted container, surviving sleep through the snapshot.
- Python in the `agent` container may import from a writable path (`sitecustomize.py`, a `.pth`
  file, `PYTHONPATH`), which turns any shared file into code.
- Symbolic links planted in the shared volume can make the snapshotter or a file tool read or
  overwrite private files.
- Containers in one Kubernetes pod share a network namespace. Any HTTP server of the `agent`
  container on `127.0.0.1` (Hermes API server, dashboard, an IPC port) is reachable from the
  terminal.

The `terminal` container must therefore be treated as hostile to the `agent` container, and the
boundary must hold at file, process and socket level, not only at container level.

## Decision

1. **`HERMES_HOME` is never mounted in `terminal`.** It lives on the `home` volume, mounted only
   in `agent`. The only exception is a read-only view of `HERMES_HOME/skills/` at
   `/opt/kumoren/skills`, so skill scripts can be run; the terminal can never change what the
   agent loads.
2. **Trusted parts are rendered, read-only and not persisted.** `config.yaml`, `plugins/` and
   `hooks/` are rendered by the `restore` init container from the hub profile onto a separate
   read-only volume and mounted over their paths in `HERMES_HOME`. They are not part of the
   `home` archive; an archive that contains them is rejected.
3. **Trusted packages exist only in the image.** Hermes and `kumoren-runtime` are installed in the
   read-only root file system of the runtime image. `PYTHONNOUSERSITE=1`; no `PYTHONPATH`, `.pth`
   file or configured directory (`external_dirs`, plugin path) points to `/work` or `/tmp`.
   `restore` refuses to start the agent if the rendered configuration does.
4. **`/work` is data only for `agent`.** `kumoren-runtime` never imports, sources, executes or
   reads configuration from `/work`. Hermes file tools are confined to `/work` and cannot write
   `HERMES_HOME` except through Hermes' memory and skill code paths. Commands never run in
   `agent`; if the terminal is unavailable the tool call fails with `terminal_unavailable`.
5. **Links and unpack rules.** The snapshotter opens files with `O_NOFOLLOW`, stays on one file
   system and stores links as links. On restore: no absolute paths, no `..`, no hard links, no
   device or FIFO files, no setuid or setgid bits; the `home` archive contains no symbolic links;
   `work` links must be relative and resolve inside `/work`; ownership is normalised. Archives are
   verified against the manifest digests before unpacking
   ([ADR-0028](0028-workspace-snapshots-two-archives.md)).
6. **No listening sockets in `agent`.** The `agent` container listens on no TCP or UDP port,
   including loopback. Hermes' API server, dashboard and messenger gateways are disabled in the
   rendered configuration. Internal IPC uses Unix sockets in `/run/kumoren`, a volume not mounted
   in `terminal`. The only channel between the containers is `exec.sock`, owned by `kumoren-exec`
   in the terminal, to which the agent connects as a client with a per-wake exec key.
7. **Credentials stay in `agent`.** The pod credential and turn tokens exist only in `agent`. The
   hub, model gateway and MCP gateway are reachable from the terminal's network namespace but
   reject every request without a credential. `shareProcessNamespace` is false, so the terminal
   cannot read the agent's environment or memory.
8. **Checks.** Manifest, unpack and trusted-parts checks run at every restore; a failure is a wake
   failure (`restore_rejected`) and a security audit event, never a silent repair. Permission,
   loopback and credential checks run in the postflight probe pod at install and upgrade, in the
   runtime release eval, and on a 1 % sample of wakes.

## Rejected alternatives

- **One container for Hermes and commands.** Simplest, and Hermes' default. Rejected: every
  command would run with access to `HERMES_HOME`, the pod credential and the turn token.
- **Shared `HERMES_HOME` with a file-name deny list in the terminal backend.** Text matching on
  paths inside the model's command line is not a boundary (links, `cd`, interpreters).
- **Separate pod for the terminal.** Gives a separate network namespace, but doubles pod count and
  start latency (wake p95 target ≤ 10 s) and requires a network transport for every command.
  Authentication plus the absence of listening sockets gives the same protection for the control
  API at lower cost. It remains possible later behind the same `exec.sock` protocol.
- **Authentication on a loopback HTTP port of the agent.** Possible, but every additional listener
  is attack surface; Unix sockets on an unshared volume remove the question.
- **Read-only `/work` in `agent`.** Would break Hermes file tools, which are the main way the agent
  edits files.

## Consequences

- Hermes runs with a subset of its features: no built-in API server, dashboard or messenger
  gateway inside the pod; the hub's channel adapter provides channels.
- Skills that need to write their own state must write it under `/work`; such state is data, never
  configuration.
- The `restore` container must render the profile at every wake; profile changes take effect only
  at the next wake or restart between turns.
- `kumoren-exec` and the terminal backend are own code (no reference) and must be fuzzed for
  path and argument handling.
- Postflight must run a probe pod with the same pod template; a cluster whose container runtime
  cannot honour the template blocks agent enablement ([chapter 12](../spec/12-installation.md)).

## Verification

- From `terminal`: writing to `HERMES_HOME`, `/opt/kumoren/skills`, the rendered configuration,
  plugins and hooks fails; `HERMES_HOME` and `/run/kumoren` are absent; `/proc` lists only
  terminal processes.
- From `terminal`: a scan of all TCP ports on `127.0.0.1` and `::1` finds nothing owned by `agent`;
  calls to the Runtime API, model gateway and MCP gateway without a token return `401`.
- A file planted as `/work/sitecustomize.py`, `/work/.hermes/config.yaml`, or a link
  `/work/h -> /home/agent/.hermes`, has no effect on the next turn and is archived as plain data or
  as a link.
- A `home` archive with a symbolic link or with `config.yaml`, `plugins/` or `hooks/`, and a `work`
  archive with `../x`, an absolute path, a hard link, a device file or an escaping link, are
  rejected at restore with `restore_rejected`.
- With `exec.sock` removed, a terminal tool call fails with `terminal_unavailable` and no command
  runs in `agent`.
