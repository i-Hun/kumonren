# Several replicas

Run two or more hubs, engines, launchers and sandbox proxies in Kubernetes. Upgrades then have no downtime, and the loss of one pod or node stops nobody.

```sh
helm upgrade --install kumonren deploy/helm/kumonren --namespace "$NAMESPACE" \
  -f deploy/helm/replicated.yaml -f kumonren.yaml --wait --timeout 30m
```

[replicated.yaml](../../deploy/helm/replicated.yaml) is a start for about a thousand people, not a measured limit. Each hub opens up to 31 PostgreSQL connections with the default `hub.databaseConnections`; allow for twice your hubs during an upgrade.

## What happens when a part is gone

| Part | How it works | After a loss |
|---|---|---|
| Hub | Every hub serves requests. One, elected in PostgreSQL, also runs chats, schedules, boards and cleaning | Others go on serving. Another is elected as soon as PostgreSQL drops the session of the lost one: at once for a crash, in about 25 seconds for a lost node. A model request that was on its way is sent again after its timeout, and may be paid twice |
| Engine | Each works on its own turns | Another continues a turn when its claim ends, after 20 seconds by default |
| Launcher | One works and holds a Lease, the others wait | Another works after about 15 seconds. The outcome of a command that ran is unknown, and the model is told so |
| Sandbox proxy (`egress`) | Each serves any sandbox | Its open connections break |

With `launcher.replicas` above one the Role of the launcher also lets it change pods of the namespace and one Lease. In a [restricted namespace](install.md#in-a-restricted-namespace) only the hub and engine have replicas, and `disruptionBudgets` stays off.

## Upgrade

Back up, build and set the new images, then run the command above. New hubs start beside old ones. A stopping hub takes no new requests and waits up to `hub.drainSeconds` for open ones, so an upgrade may take minutes. The launcher does the same for its commands. Changing `launcher.hosts` or the proxy image stops all sandbox proxies for a moment.

The migrations run while the old hubs serve. Stop every hub first where [the upgrade notes](operator.md#upgrade) say so, and when you come from a release without this page.

## PostgreSQL

The hubs need one address that always leads to the primary, and a server that somebody promotes. Use a managed database with automatic failover, or an operator such as [CloudNativePG](https://cloudnative-pg.io/): point `DATABASE_URL` at its `-rw` Service and let a commit wait for a standby, as [this example](../../deploy/kind/postgres-cluster.yaml) does. Behind a pooler also set `DATABASE_DIRECT_URL`.

During a failover nobody can work. The hub that led restarts, the others reconnect. A turn whose answer came in that moment may fail.

The two servers of [Compose](install.md#two-hubs-and-synchronous-postgresql) need a person to promote one.

## Rehearse and measure

On a computer that does nothing else:

```sh
# Upgrade, loss of each part and PostgreSQL failover in a throwaway cluster.
# Download the manifest of CloudNativePG 1.30.3 first.
deploy/kind/up.sh
CNPG_MANIFEST=cnpg-1.30.3.yaml deploy/kind/replicas-smoke.sh

# The load of about a thousand people, then the most that one and two hubs carry.
python3 test/scenarios/load/run.py --profile thousand --report thousand.json
python3 test/scenarios/load/capacity.py --hubs 1 2 --report capacity.json
```

The profile has 300 people online and 1.5 turns a second, three times that in a burst. The model and the sandboxes are scripted, so the figures are those of Kumonren and PostgreSQL. A hub gets two processors. Results count only from a run that says `PASSED` without `on a busy computer`.
