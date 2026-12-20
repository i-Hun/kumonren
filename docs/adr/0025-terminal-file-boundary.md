# ADR-0025: Terminal file boundary inside the agent pod

> Post-probe amendment to `5d6d9df`: The layout below is personal only. §6 disables team/service shells and writable sharing, including delegated tasks.

Status: accepted (20 December 2026).

Closes review **B05**: private `KUMOREN_HOME` and trusted packages only in the `agent` container; the
shared volume carries data only; the `terminal` container cannot write configuration, hooks,
plugins or skills; manifests, permissions and symbolic links are checked on unpack; the control API
is not reachable through the shared loopback. Specification:
[06-hermes-lifecycle.md §6.3–6.4](../spec/06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05).

## Context

[ADR-0008](0008-code-sandbox.md) split the agent pod into an `agent` container (Kumoren Engine)
and a `terminal` container that runs commands produced by the model. The
earlier text said that "both containers mount the workspace". The review found that this sentence
does not define a boundary:

- If `KUMOREN_HOME` is part of the shared workspace, the `terminal` container can rewrite
  `config.yaml` or poison private notes. Treating that content as code could persist an attack
  across wakes.
- Loading a BEAM module or startup option from a writable path would turn shared data into code.
- Symbolic links planted in the shared volume can make the snapshotter or a file tool read or
  overwrite private files.
- Containers in one Kubernetes pod share a network namespace. Any HTTP server of the `agent`
  container on `127.0.0.1` (for example, an IPC port) is reachable from the
  terminal.

The `terminal` container must therefore be treated as hostile to the `agent` container, and the
boundary must hold at file, process and socket level, not only at container level.

## Decision

1. **`KUMOREN_HOME=/home/agent/.kumoren` is private.** Only `agent` mounts the private
   `home` at runtime. No skill path is shared with `terminal`. Skills are instruction data,
   never scripts, loadable modules or executable packages.
2. **Trusted configuration is rendered, not restored.** At each wake the `restore` init
   container renders `config.yaml` from the trusted hub profile onto a separate volume mounted
   read-only over the home path in `agent`. Reject archives containing it, `hooks/`, `plugins/`
   or the disposable SQLite cache `state.db` (including journals and sidecars).
3. **Only the immutable engine image supplies code.** No third-party hooks, plugins or self-update.
   No code path, startup option or configuration source may point into writable home, `/work`
   or `/tmp`. Reject a profile that permits this.
4. **`/work` is data only for `agent`.** Kumoren Engine never loads code or configuration from
   `/work`. File tools are confined to `/work`; only dedicated policy-checked operations can
   update private notes or skill data. Commands never run in `agent`; if the terminal is
   unavailable the tool call fails with `terminal_unavailable`.
5. **Links and unpack rules.** Apply [§6.3](../spec/06-hermes-lifecycle.md#63-agent-and-terminal-boundary-closes-b05)
   to snapshot, file tools and extraction. Resolve every component beneath the pinned root
   without crossing mounts; `O_NOFOLLOW` on the leaf alone is insufficient. Store safe `work`
   links as links. On restore: no absolute paths, no `..`, no hard links, no
   device or FIFO files, no setuid or setgid bits; the `home` archive contains no symbolic links;
   `work` links must be relative and resolve inside `/work`; ownership is normalised. Archives are
   verified by the hub before filtering; the init container checks the signed view and its
   digests before unpacking
   ([ADR-0028](0028-workspace-snapshots-two-archives.md)).
6. **No listening sockets in `agent`.** The `agent` container listens on no TCP or UDP port,
   including loopback. No API server, dashboard or messenger gateway runs in the pod. Private
   IPC stays in `/run/kumoren`, absent from `terminal`. Only `/run/kumoren-exec/exec.sock`
   on the separate exec volume crosses the boundary: `kumoren-exec` listens and the agent
   connects as client with a per-wake key.
7. **Credentials stay in `agent`.** The pod credential and turn tokens exist only in `agent`. The
   hub, model gateway and MCP gateway are reachable from the terminal's network namespace but
   reject every request without a credential. `shareProcessNamespace` is false, so the terminal
   cannot read the agent's environment or memory. Do not mount service-account tokens; deny metadata egress.
8. **Checks.** Manifest, unpack and trusted-parts checks run at every restore; a failure is a wake
   failure (`restore_rejected`) and a security audit event, never a silent repair. Permission,
   loopback and credential checks run in the postflight probe pod at install and upgrade, in the
   runtime release eval, and on a 1 % sample of wakes.

## Rejected alternatives

- **One container for engine and commands.** Rejected: every
  command would run with access to `KUMOREN_HOME`, the pod credential and the turn token.
- **Shared `KUMOREN_HOME` with a file-name deny list in the terminal backend.** Text matching on
  paths inside the model's command line is not a boundary (links, `cd`, interpreters).
- **Separate pod for the terminal.** Gives a separate network namespace, but doubles pod count and
  start latency (wake p95 target ≤ 10 s) and requires a network transport for every command.
  Authentication plus the absence of listening sockets gives the same protection for the control
  API at lower cost. It remains possible later behind the same `exec.sock` protocol.
- **Authentication on a loopback HTTP port of the agent.** Possible, but every additional listener
  is attack surface; Unix sockets on an unshared volume remove the question.
- **Read-only `/work` in `agent`.** Would break engine file tools, which are the main way the agent
  edits files.

## Consequences

- The hub provides channel integrations. The engine never executes a skill. Work produced by
  authorised commands belongs under `/work`, never on the release code path.
- The `restore` container must render the profile at every wake; profile changes take effect only
  at the next wake or restart between turns.
- `kumoren-exec` and the terminal backend are own code (no reference) and must be fuzzed for
  path and argument handling.
- Postflight must run a probe pod with the same pod template; a cluster whose container runtime
  cannot honour the template blocks agent enablement ([chapter 12](../spec/12-installation.md)).

## Verification

- From `terminal`: home, `/opt/kumoren/skills`, trusted configuration and `/run/kumoren`
  are absent; `/proc` lists only terminal processes. No write can change the engine profile.
  Verify only the exec endpoint is shared; no metadata access or service-account token.
- From `terminal`: a scan of all TCP ports on `127.0.0.1` and `::1` finds nothing owned by `agent`;
  calls to the Runtime API, model gateway and MCP gateway without a token return `401`.
- A planted `/work/evil.beam` or `/work/.kumoren/config.yaml` stays inert across wakes.
  An escaping link `/work/h -> /home/agent/.kumoren` is rejected, never followed. Race an intermediate directory
  swap during snapshot, extraction and file reads: no access beyond the pinned root.
- A `home` archive with a symbolic link or with `config.yaml`, `state.db`, `plugins/` or `hooks/`, and a `work`
  archive with `../x`, an absolute path, a hard link, a device file or an escaping link, are
  rejected at restore with `restore_rejected`.
- With `exec.sock` removed, a terminal tool call fails with `terminal_unavailable` and no command
  runs in `agent`.
