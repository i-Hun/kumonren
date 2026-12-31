# Hosts of sandboxes

A sandbox reaches the hosts that you list and nothing else. The list is `SANDBOX_HOSTS` in `.env` (Compose) or `launcher.hosts` (chart), with commas in the first and as a list in the second. Without it a sandbox has no way out. Administrators narrow it for teams on the pages of teams; a list there never adds a host.

## Rules

| Rule | What it lets through |
|---|---|
| `pypi.org` | this name on port 443 |
| `git.example.com:8443` | this name on port 8443 |
| `*.example.com` | every name with one label before `example.com`: `a.example.com`, but neither `example.com` nor `a.b.example.com` |
| `private:wiki.example.com` | this name, also when its address is private |

`*.` needs two labels after it and cannot be private. A port and `*.` can go together. No rule names an address.

On Kubernetes a private host also needs its address in `egress.privateRanges`, such as `10.20.0.5/32`. The proxy behind the launcher sees addresses, not rules, so any allowed name that resolves into these ranges is let through: keep them small.

What a sandbox sends over HTTPS is not opened: a rule is a host and a port. Methods and paths are for [keyed requests](keyed-requests.md), which the hub sends itself and which go to port 443 only.

## See what a rule matches before you save it

With `hub` as [Run it](operator.md) defines it:

```sh
hub preview-hosts '*.example.com,private:wiki.example.com' files.example.com wiki.example.com:8443
```

For each rule it prints which hosts match it: those that you gave and those that sandboxes asked for lately, refused or let through, as [the action log](action-log.md) holds them. Hosts that no rule matches come last. It reads the rules as the launcher does, and says which one is wrong.
