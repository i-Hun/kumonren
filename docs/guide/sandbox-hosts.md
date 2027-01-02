# Hosts of sandboxes

A sandbox reaches the hosts that you list and nothing else. The list is `SANDBOX_HOSTS` in `.env` (Compose) or `launcher.hosts` (chart), with commas in the first and as a list in the second. Without it a sandbox has no way out. When `up.sh` or the first `kumonren install` of Compose creates `.env`, it writes `*`: every public host. An existing `.env`, also one you wrote yourself, and the Helm chart stay as they are.

**The risk of `*`:** a hostile page or file that an agent reads can make it send data to any address. To restrict it, list only the hosts your agents need, such as `github.com,pypi.org,files.pythonhosted.org,registry.npmjs.org`, and run `up.sh` or `kumonren install` again; an empty list closes the network. A listed host can receive data too, such as a push with a stranger's token.

Administrators narrow it for teams on the pages of teams; a list there never adds a host.

## Rules

| Rule | What it lets through |
|---|---|
| `pypi.org` | this name on port 443 |
| `git.example.com:8443` | this name on port 8443 |
| `*.example.com` | every name with one label before `example.com`: `a.example.com`, but neither `example.com` nor `a.b.example.com` |
| `private:wiki.example.com` | this name, also when its address is private |
| `*` | every name on ports 443 and 80 whose address is public |

`*.` needs two labels after it and cannot be private. A port and `*.` can go together. No rule names an address, so `https://1.1.1.1` stays closed, with `*` too. In the list of a team or an agent `*` takes nothing away on its two ports.

Private addresses, loopback and cloud metadata are refused whatever a name resolves to; `private:` opens the private ones only. The public addresses of your own computer would pass no firewall on the way, so Compose refuses them too: those of its network cards and the one behind `KUMONREN_PUBLIC_URL`, found at each start of `up.sh` or `kumonren`. Add an address that only your router has to `SANDBOX_REFUSED` in `.env`, such as `203.0.113.5/32`, with commas between several. On Kubernetes list nodes and load balancers in `egress.refusedRanges`. These refusals hold for `private:` hosts too, except for the private ranges that those may have.

A host that fits both `*` or `*.example.com` and `private:wiki.example.com` follows the second: only the exact name may have a private address.

With Compose a private host may have any address within `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`. On Kubernetes it also needs its address in `egress.privateRanges`, such as `10.20.0.5/32`. Only ranges within `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16` are taken. The private hosts then get a proxy of their own, the pod `<release>-egress-private`: any of them may reach all of the ranges, so keep these small. The other hosts never reach a private address.

The `hosts` of a [written agent](quarantine.md) are these rules without `private:`. They narrow the list and never add to it; a private host stays private.

A rule is a host and a port: it does not filter methods or paths. HTTPS passes the proxy closed: only the host and its port are seen. Methods and paths are for [keyed requests](keyed-requests.md), which the hub sends itself and which go to port 443 only.

## See what a rule matches before you save it

With `hub` as [Run it](operator.md) defines it:

```sh
hub preview-hosts '*.example.com,private:wiki.example.com' files.example.com wiki.example.com:8443
```

For each rule it prints which hosts match it: those that you gave and those that sandboxes asked for lately, refused or let through, as [the action log](action-log.md) holds them. Hosts that no rule matches come last. It reads the rules as the launcher does, and says which one is wrong.

## When a sandbox does not reach a host

The log of the launcher names the sandbox and the host, once an hour for the two:

| Line | Meaning |
|---|---|
| `denied` | No rule allows the host, or its address is private and may not be |
| `not reached` | The host is allowed, but the connection failed: look at the host and the network, not at the rules |

The proxy behind it, the service `egress` of Compose or `deployment/kumonren-egress`, logs why it refused an address. A host that no rule allows never gets there.
