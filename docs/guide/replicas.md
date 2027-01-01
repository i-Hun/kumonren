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
| Sandbox proxy (`egress`, and `egress-private` with `private:` hosts and `egress.privateRanges`) | Each serves any sandbox | Its open connections break |

A launcher that cannot renew its Lease for 10 seconds ends itself, and its commands end with it. Nothing else keeps two from working at once, which has two consequences:

- When the Kubernetes API is away for longer, the working launcher stops, and no other takes over until the API is back.
- A node that stands still for more than about 15 seconds and then goes on may handle requests for a moment beside the new launcher.

With `launcher.replicas` above one the Role of the launcher also lets it change pods of the namespace and one Lease. In a [restricted namespace](install.md#in-a-restricted-namespace) only the hub and engine have replicas, and `disruptionBudgets` stays off.

## Upgrade

Back up, build and set the new images, [apply `deploy/admission`](install.md#in-kubernetes), then run the command above. New hubs start beside old ones. A stopping hub takes no new requests and waits up to `hub.drainSeconds` for open ones, so an upgrade may take minutes. The launcher waits for its commands too, up to `launcher.drainSeconds`. The next one works at once and takes over their lists of allowed hosts, so they can still open connections. For `launcher.drainSeconds` and half a minute after the stop, a new command in such a sandbox reaches only hosts that the handed over lists allow too. An open connection through the old launcher lasts until that one ends. Changing `launcher.hosts` or the proxy image stops each sandbox proxy that it changes for a moment.

Going from one launcher to several, stop the old one first, because it knows nothing of the Lease: `kubectl --namespace "$NAMESPACE" scale deployment/kumonren-launcher --replicas=0`, wait until its pod is gone, then upgrade.

A new budget in the Secret counts from the moment when a hub with it leads, which is at the latest the end of the upgrade.

The migrations run while the old hubs serve. One that waits for a table, as during a backup, steps aside after three seconds and tries again for about twenty minutes. Stop every hub first where [the upgrade notes](operator.md#upgrade) say so, and when you come from a release without this page. Add or change sign-in providers on the Sign-in settings page only after every hub is replaced, because an older hub does not know them or their keys.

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
