# ADR-0013: Separate control plane and compute plane

Status: proposed (20 December 2026)
Amended 20 December 2026: the queue is Oban and executors are modules of the Elixir hub release in v1, without a separate runner protocol ([ADR-0018](0018-hub-and-ui-elixir-liveview.md), [ADR-0019](0019-review-items-and-v1-guards.md)); Databricks comparison added below.

## Context
Agents do two different kinds of work. Directing work (talking to the user,
choosing skills and tools, reading memory, deciding what to run) is light,
mostly waits on the model and must be always reachable. Computing (builds,
test suites, data processing, model training, long scripts) is heavy, needs
CPU or GPU for minutes to hours, competes for scarce hardware and must be
queued, limited and accounted. Running both in the same place either sizes every
agent for the heaviest job or lets one heavy job starve everybody's agents.

Reference models: GitLab Runner (pull-based runners with tags and pluggable
executors), Airflow, Argo Workflows and Kubeflow Pipelines (container steps,
artifacts in an object store), Slurm (queues, partitions, fair share,
accounting), Ray (distributed compute inside one job), JupyterHub with Dask
Gateway (per-user interactive servers and clusters behind a proxy, idle culling).

## Decision
1. **Two planes.** The control plane is the hub, the gateways and the agent
   pods (ADR-0001): tasks, skills, MCP tools, access, memory, schedules. The
   agent pod runs only light commands in its `terminal` container (file
   edits, `git`, search, short scripts) under a small CPU/RAM limit and a
   per-command timeout. Everything heavier is a **job** on the compute plane:
   a separate pool of CPU and GPU capacity with its own queue and quotas.
2. **Job spec** (`kumoren.dev/job/v1`), submitted by the agent through the
   `compute` MCP server of the hub (`job.submit`, `job.status`, `job.logs`,
   `job.cancel`, `session.open`):
   - `image` by digest, from the team's allowed registries;
   - `command`, `env` (no secrets);
   - `inputs`: immutable references only — a workspace snapshot digest, a git
     commit or bundle, artifact digests, dataset URIs the agent may read;
   - `outputs`: paths collected as artifacts after the run;
   - `resources`: CPU, memory, GPU count and class, ephemeral disk;
   - `limits`: deadline, retries, budget;
   - `grants`: **names** of credentials the job needs (exact object,
     model gateway, an MCP tool grant), never values;
   - `egress` allow-list, `queue`, `priority`, `idempotency_key`.
3. **Credentials for the duration of the job.** At admission the hub checks
   the grants against the user's or team's policy and mints scoped tokens that
   expire no later than the job deadline (exact-object upload URLs, source-independent download URLs or authenticated hub reads for protected inputs, a model
   gateway token with its own budget, an MCP token for the named tools). The
   runner mounts them as files; revocable tokens are revoked when the job ends; signed URLs expire by TTL and are
   never written to the spec, logs or artifacts. The job acts as
   `job:<id>` on behalf of the agent's principal and is audited as such.
4. **Results and logs** go to the object store under `jobs/<job_id>/`:
   `logs/` (stdout and stderr in chunks, streamed live and kept for a retention
   period), `artifacts/` (content-addressed by digest) and `result.json` (exit
   status, resource usage, artifact digests, metrics the job reported). The
   hub keeps the job row and its events in PostgreSQL. The agent receives the
   result summary and a bounded log tail, never the full log in its prompt.
5. **The agent does not hold a turn while a job runs.** `job.submit` returns a
   job id; the turn ends with a checkpoint (same mechanism as approvals). When
   the job finishes, fails or exceeds its deadline, the hub puts a
   `job.finished` event in the agent's mailbox, wakes the agent pod and runs a
   continuation turn with the result. Only jobs expected to finish in under
   about a minute may be awaited inside the turn (`wait: inline`), with a live
   log tail. The user sees running jobs and their logs in the UI.
6. **Interactive terminal versus batch job.**
   - Micro-commands (dozens per turn) run in the agent pod's `terminal`
     container with millisecond latency; they are never queued as jobs.
   - Heavy interactive work (debugging a training run, a GPU notebook, a
     remote shell on a big machine) is an **interactive session**: a leased
     container on the compute plane with an idle timeout and a maximum
     lifetime, reached through the hub's proxy (exec/WebSocket). This is the
     JupyterHub/Dask Gateway model.
   - Everything else is a batch job. Routing rule: GPU, more than the agent
     pod's limit, or expected duration above a few minutes → compute plane.
7. **Runners pull work.** A runner registers with a token and its
   capabilities (executor, CPU architecture, GPU classes, tags) and leases jobs
   from the hub queue, like GitLab Runner. Runners can therefore live in another
   cluster, another network zone or on GPU servers outside Kubernetes; the hub
   does not need their credentials. Executors:
   - `kubernetes`: one Job pod per job in the compute namespace; uses Kueue for
     GPU fair sharing if the cluster already has it, otherwise the hub's own
     queue and quotas are the only admission;
   - `local`: the single-machine mode — rootless Podman/Docker on the same host,
     resources mapped to cgroup limits, GPUs through CDI;
   - later: `slurm` (through `slurmrestd`) and `ssh` to fixed hosts.
   The job spec, API, artifact layout and agent tools are the same for every
   executor.
8. **Queue and quotas** are hub tables (PostgreSQL `SKIP LOCKED` queue, ADR-0004):
   per team concurrent CPU and memory, GPU-hours per period, priority classes.
   Usage is recorded per job for chargeback.
9. **Workspace exchange is one-way per phase.** A job reads an immutable
   snapshot of the inputs and writes artifacts; it never syncs back into a live
   workspace. The agent applies results deliberately (unpack an artifact, apply
   a patch, read a report).

The runner is a mode of the hub release (`kumoren runner`, Gleam on BEAM),
talking to the Kubernetes API and the Podman REST API over HTTP.

## Rejected
- Running heavy work in the agent pod: every agent sized for the worst job or
  heavy jobs starving interactive agents; GPUs attached to sleeping agents.
- One job per shell command: queue admission, pod start and image pull add
  seconds per step; a 20-step debugging loop becomes minutes.
- A DAG engine (Airflow, Argo Workflows, Kubeflow Pipelines) as the core: the
  agent is the orchestrator and decides the next step after each result. Argo
  and Kubeflow also need CRDs and cluster-wide RBAC. A job may still call an
  existing workflow engine of the customer through an MCP tool.
- Ray as the compute plane: excellent inside a job for distributed work (a job
  may start a Ray cluster), but KubeRay needs CRDs and Ray is not a scheduler
  for heterogeneous user containers.
- Slurm as a requirement: many customers do not run it; it is an executor.
- Sharing a writable volume between the agent and its jobs: conflicting writes
  and node pinning; immutable inputs and artifacts are simpler to reason about.

## Consequences
- The hub gets a job API, queue, quota tables and a runner protocol; the
  runner is a second process mode of the same release.
- Long jobs cost no agent compute and no tokens while they run.
- Agents need skills that know when to submit a job, how to pack inputs and how
  to read results; these ship as platform skills with evals.
- GPU capacity is shared and accounted by team instead of being tied to agents.
- Single-machine installs run the same jobs on the local executor, limited by
  the host.

## Would change it
- Customers that already run a batch system everywhere (Slurm, a GitLab Runner
  fleet) → that executor first.
- Interactive sessions dominating GPU use → reservation calendar for GPU
  sessions, not only a queue.

## Comparison with Databricks

Databricks splits a vendor-hosted control plane (UI, API, metadata,
scheduler) from a compute plane that runs either in the customer's cloud
account (classic) or in Databricks' account (serverless); classic compute
connects out to the control plane over HTTPS with no inbound ports
([architecture](https://docs.databricks.com/aws/en/getting-started/high-level-architecture),
[secure cluster connectivity](https://docs.databricks.com/aws/en/security/network/classic/)).
Kumoren takes the split, the outbound-only connection, compute policies with
required cost tags, and usage as queryable tables, but both planes run at the
customer, in one cluster or several; there is no vendor-hosted compute and no
consumption billing. Full mapping:
[references.md, section 1.2](../references.md#12-databricks-architecture-patterns-only).
