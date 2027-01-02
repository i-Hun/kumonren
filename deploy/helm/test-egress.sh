#!/bin/sh
# Only the `private:` hosts get a proxy with private ranges, and only ranges of
# private networks are taken.
set -eu
cd "$(dirname "$0")"

fail() { printf '%s\n' "$1" >&2; exit 1; }
render() { # HOSTS RANGES TEMPLATE, the first two as JSON
  helm template team kumonren --kube-version 1.32.0 --set launcher.enabled=true \
    --set-json "launcher.hosts=$1" --set-json "egress.privateRanges=$2" \
    --show-only "templates/$3.yaml" 2>&1
}
count() { printf '%s\n' "$1" | grep -Fc -- "$2" || true; }

all='["*.example.com","private:wiki.example.com:8443"]'
range='["10.20.0.5/32"]'
proxies=$(render "$all" "$range" egress)
[ "$(count "$proxies" 'kind: Deployment')" = 2 ] || fail 'the private hosts have no proxy of their own'
[ "$(count "$proxies" 'allow_ranges: ["10.20.0.5/32"]')" = 1 ] || fail 'not one proxy has the ranges'
[ "$(count "$proxies" 'cidr: "10.20.0.5/32"')" = 1 ] || fail 'not one policy has the ranges'
[ "$(count "$proxies" 'allowed_domains: ["wiki.example.com"]')" = 1 ] || fail 'the private proxy has other hosts'
[ "$(count "$(render "$all" "$range" launcher)" 'value: team-egress-private}')" = 1 ] ||
  fail 'the launcher does not know the private proxy'

# Cloud services of a node are on public addresses too.
[ "$(count "$proxies" 'deny_ranges: ["168.63.129.16/32",')" = 2 ] || fail 'a proxy reaches services of the cloud'

# The rule * opens the public proxy alone, and port 80 beside the others.
proxies=$(render '["*","private:wiki.example.com:8443"]' "$range" egress)
[ "$(count "$proxies" 'action: open')" = 1 ] || fail 'the rule * opens not just one proxy'
[ "$(count "$proxies" 'allowed_domains: ["wiki.example.com"]')" = 1 ] || fail 'the rule * opens the private proxy'
[ "$(count "$proxies" 'port: 80}')" = 1 ] || fail 'the rule * lacks port 80'
[ "$(count "$(render "$all" "$range" egress)" 'action: open')" = 0 ] || fail 'a list of hosts opens every host'
[ "$(count "$(render "$all" "$range" egress)" 'port: 80}')" = 0 ] || fail 'a list of hosts opens port 80'
if render '["*:80"]' '[]' egress >/dev/null; then fail 'accepted *:80'; fi

# One proxy without private ranges, or without a host for them.
for case in "$all []" "[\"pypi.org\"] $range"; do
  proxies=$(render "${case% *}" "${case##* }" egress)
  [ "$(count "$proxies" 'kind: Deployment')" = 1 ] || fail "not one proxy: $case"
  [ "$(count "$proxies" 'allow_ranges: [')" = 0 ] || fail "ranges for every host: $case"
done

for good in 10.0.0.0/8 172.31.255.0/24 192.168.1.0/28; do
  render "$all" "[\"$good\"]" egress >/dev/null || fail "refused $good"
done
for bad in 0.0.0.0/0 ::/0 127.0.0.0/8 169.254.169.254/32 100.100.100.200/32 banana \
  10.0.0.0/7 172.16.0.0/11 172.32.0.0/16 192.168.0.0/15 10.0.0.5 10.0.0.256/32 \
  010.0.0.0/8 10.0.0.0/33 fd00::/8; do
  if error=$(render "$all" "[\"10.20.0.5/32\",\"$bad\"]" egress); then fail "accepted $bad"; fi
  [ "$(count "$error" "\"$bad\" is not a range within")" != 0 ] || fail "$bad: $error"
done
if render '["a.example.com:65536"]' '[]' egress >/dev/null; then fail 'accepted port 65536'; fi
