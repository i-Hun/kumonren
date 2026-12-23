//// `SandboxPolicy` of `proto/sandbox.proto`, version 0.1.11: what a sandbox may
//// write and where it may connect. Pure.

import gleam/list
import sandbox/domain.{type Host}
import sandbox/openshell/wire

/// HTTPS only. Nobody on the way can change what a sandbox gets through it.
const port = 443

/// Writes only to its directory and `/tmp`, connects only to these hosts.
/// Without the kernel's Landlock the sandbox does not start. OpenShell takes a
/// new list for a sandbox that exists, but no other change.
pub fn policy(hosts: List(Host)) -> BitArray {
  let files =
    wire.message([
      wire.flag(1, True),
      wire.texts(2, ["/bin", "/usr", "/lib", "/lib64", "/etc", "/proc"]),
      wire.texts(2, ["/dev/urandom"]),
      wire.texts(3, ["/tmp", "/dev/null"]),
    ])
  wire.message([
    wire.number(1, 1),
    wire.bytes(2, files),
    wire.bytes(3, wire.text(1, "hard_requirement")),
    network(hosts),
  ])
}

/// One rule for every program of the sandbox, or none without hosts.
fn network(hosts: List(Host)) -> BitArray {
  case hosts {
    [] -> <<>>
    _ -> {
      let rule =
        wire.message([
          wire.text(1, "hosts"),
          list.map(hosts, endpoint) |> wire.message,
          wire.bytes(3, wire.text(1, "/**")),
        ])
      wire.bytes(5, wire.message([wire.text(1, "hosts"), wire.bytes(2, rule)]))
    }
  }
}

/// OpenShell lets a host that is named exactly lead to a private address, unless
/// its advisor proposed the host, which `advisor_proposed`, field 18, says. With
/// it every address of the host must be public.
fn endpoint(host: Host) -> BitArray {
  wire.bytes(
    2,
    wire.message([
      wire.text(1, domain.host_name(host)),
      wire.number(2, port),
      wire.flag(18, True),
    ]),
  )
}
