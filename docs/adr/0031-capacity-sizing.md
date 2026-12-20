# ADR-0031: Capacity sizing per dimension, then reserve and HA

> Post-probe amendment to `5d6d9df`: §14 owns sizing, disk units, node loss and burst feasibility. The worked example is not a procurement guarantee.

Status: accepted (20 December 2026).

Closes review **B11**: the cluster size is computed for each resource dimension independently (CPU,
memory, pods per node, IP addresses, storage), the maximum is taken, and only then burst reserve,
node loss and failure domains are added; 1,000 accounts are not 1,000 concurrent turns or awake pods;
cost is stated in node-hours; the morning login and schedule burst is measured, not assumed away.
Specification: [14-performance-and-quality.md](../spec/14-performance-and-quality.md#143-per-dimension-capacity-of-the-agent-pool).

## Context

The earlier sizing for the company profile did not fit its own pod requests. With nodes of
8 vCPU / 32 GB and an agent pod request of 0.5 vCPU, the CPU dimension alone allows at most 16 pods
per node; 100–170 concurrent pods therefore need at least 7–11 agent nodes before any reserve, while
the earlier figure was smaller. The review also found that:

- memory, pods per node, IP addresses and ephemeral storage were not checked at all, although any
  of them can be the binding dimension with a different node shape or CNI;
- reserve was mixed into a single dimension instead of being added after the maximum;
- the number of accounts was used as if it were the number of concurrent turns;
- a hypothetical always-on design (every account with a running pod) was not compared, so the value
  of sleep/wake was invisible: 1,000 × 0.5 vCPU = 500 vCPU, at least 63 nodes;
- cost was stated without a unit a company could price;
- the burst after morning login and at schedule times was not part of the sizing.

[ADR-0001](0001-control-plane-and-runtime-boundary.md) chose one sleeping pod per agent; [chapter 6](../spec/06-hermes-lifecycle.md)
fixes the pod template and the volumes, which give the per-pod requests used here.

## Decision

1. **Load vocabulary.** Sizing uses five distinct quantities: accounts `A`, daily active users `D`,
   awake agent pods `P`, concurrent turns `T` and concurrent model requests `M`. The agent pool is
   sized from `P` at the busiest 15 minutes, never from `A`. `P` is estimated by Little's law from
   sessions in the peak hour and the idle timeout, then replaced by pilot measurements.
2. **Per-dimension calculation.** For each dimension `d` in {CPU, memory, pods per node, IP
   addresses, ephemeral storage}: `pods_per_node[d] = floor(allocatable[d] / request[d])` after
   system reserve and node agents; `nodes[d] = ceil(P / pods_per_node[d])`. The floor is
   `max(nodes[d])`. With the reference shape this gives at least 7–11 nodes (raw CPU) and 8–13 nodes
   (CPU after reserve) for 100–170 pods.
3. **Reserve and HA after the maximum.** Burst reserve (`× 1.2` by default, then the measured
   peak-to-mean ratio), plus one node for node loss, rounded up for at least two failure domains:
   the §14.3.4 final count, not its intermediate burst row, for the company profile. Control services, the database and the compute plane
   are sized separately and added.
4. **Always-on comparison line.** The capacity report always shows what the same users would need
   without sleep (500 vCPU, ≥ 63 nodes raw, 72 after reserve), so the saving is explicit.
5. **Cost in node-hours.** The report states node-hours per month per pool, with and without an
   autoscaler; the company multiplies by its own price. Model tokens and compute jobs are priced
   separately. No savings from deduplication, lazy restore or low adoption are subtracted.
6. **Burst is measured.** Wakes per minute, wake queue wait, `IdpStatus` calls per minute and the
   top-of-hour schedule peak are measured in the pilot and in every wave; `runtime.max_awake` and
   `runtime.max_concurrent_wakes` protect the pool, and excess wakes queue with a visible position
   instead of leaving pods `Pending`.
7. **Recompute before purchase and each wave.** The capacity report is regenerated from measured
   values before hardware is ordered and before every rollout wave
   ([chapter 15](../spec/15-pilot-and-rollout.md#158-waves-to-1000-employees)); this is gate G4 of
   [chapter 16](../spec/16-acceptance-and-release.md#162-gates).

## Rejected alternatives

- **Size by CPU only.** Correct for the reference shape but wrong for nodes with few IP addresses
  per interface, small disks or low `maxPods`; the method must find the binding dimension itself.
- **Add reserve inside each dimension.** Double-counts reserve and hides which dimension binds.
- **Size for `A` (one pod per account always on).** 63–72 agent nodes for the same users; the
  product's sleep/wake design exists to avoid this.
- **Overcommit CPU requests (requests far below real use).** Turns the pool into a noisy-neighbour
  system with unpredictable latency; requests stay honest and limits allow short bursts.
- **Rely on future deduplication or lazy restore.** Not in v1; sizing promises only what v1 does.
- **Price in currency inside the specification.** Prices differ per company; node-hours do not.

## Consequences

- The installer's capacity report and the operations guide carry the per-dimension table, the
  reserve steps, the always-on line and node-hours.
- Preflight reports the free pod CIDR and the per-node IP limit (`PF-K8S-04`), because IP addresses
  can become binding.
- The HA default recommends 4 control nodes, not 3, so every control replica stays schedulable
  after a node loss.
- Rollout waves cannot start before the recomputed report shows enough nodes.
- Large workspaces can make object store throughput and node network the real limit at wake; the
  report checks each eligible leader in both directions (§14.3.6), not just agent NICs.

## Verification

- `AT-B11`: the calculator reproduces the worked example of chapter 14 (7–11 raw, 8–13 after
  reserve, then all §14.3.4 steps through failure-domain rounding; 500 vCPU and ≥ 63 nodes always-on).
- Changing the IP limit per node to 10 makes the IP row binding in the calculator output.
- `TP-SC-03` (100 awake) and `TP-SC-04` (170 awake) meet every SLO for one hour on a stand sized by
  the calculator, with requested CPU ≤ 85 % of the agent pool.
- `TP-SC-05` (morning burst) keeps wake queue wait within the objective of chapter 14.
- The pilot report `TP-SC-01` replaces every *assumption* in the inputs before G4.
