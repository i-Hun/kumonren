# Hosts of sandboxes

A sandbox reaches the hosts that you list and nothing else. The list is `SANDBOX_HOSTS` in `.env` (Compose) or `launcher.hosts` (chart), with commas in the first and as a list in the second. Without it a sandbox has no way out. When `up.sh` or the first `kumonren install` of Compose creates `.env`, it writes a list of code and package hosts, such as `github.com` and `pypi.org`, so `git clone` and `pip install` work. An existing `.env`, also one you wrote yourself, as for two hubs, and the Helm chart get none. Sandboxes can also send data to these hosts, such as a push with a stranger's token or a published package, so empty the list where what agents read must not leave. Administrators narrow it for teams on the pages of teams; a list there never adds a host.

## Rules

| Rule | What it lets through |
|---|---|
| `pypi.org` | this name on port 443 |
| `git.example.com:8443` | this name on port 8443 |
| `*.example.com` | every name with one label before `example.com`: `a.example.com`, but neither `example.com` nor `a.b.example.com` |
| `private:wiki.example.com` | this name, also when its address is private |

`*.` needs two labels after it and cannot be private. A port and `*.` can go together. No rule names an address.

A host that fits both `*.example.com` and `private:wiki.example.com` follows the second: only the exact name may have a private address.

On Kubernetes a private host also needs its address in `egress.privateRanges`, such as `10.20.0.5/32`. Only ranges within `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16` are taken. The private hosts then get a proxy of their own, the pod `<release>-egress-private`: any of them may reach all of the ranges, so keep these small. The other hosts never reach a private address.

The `hosts` of a [written agent](quarantine.md) are these rules without `private:`. They narrow the list and never add to it; a private host stays private.

A rule is a host and a port: it does not filter methods or paths. In Docker the proxy of the sandbox still ends TLS, under an authority of its own, so HTTPS passes through it in clear; it checks the certificate of the host itself. Methods and paths are for [keyed requests](keyed-requests.md), which the hub sends itself and which go to port 443 only.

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
| `denied` | No rule allows the host, or its address is private and may not be. With OpenShell also a name that does not resolve: the line then has `DNS resolution` in its reason, and no rule helps |
| `not reached`, on Kubernetes | The host is allowed, but the connection failed: look at the host and the network, not at the rules |

On Kubernetes the proxy behind the launcher, `deployment/kumonren-egress`, logs why it refused an address. A host that no rule allows never gets there.
