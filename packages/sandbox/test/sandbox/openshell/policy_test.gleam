//// Reads the policy back with the field numbers of `proto/sandbox.proto`.

import gleam/bit_array
import gleam/list
import protobuf as wire
import sandbox/host_rules
import sandbox/openshell/policy

fn fields(text: String) -> wire.Fields {
  let assert Ok(hosts) = host_rules.hosts(text)
  let assert Ok(fields) = wire.read(policy.policy(hosts))
  fields
}

fn inner(fields: wire.Fields, field: Int) -> wire.Fields {
  let assert Ok(fields) = wire.read(wire.get_bytes(fields, field))
  fields
}

pub fn without_hosts_there_is_no_network_test() -> Nil {
  assert wire.get_all(fields(""), 5) == []
}

pub fn every_host_is_open_for_https_and_public_addresses_only_test() -> Nil {
  // SandboxPolicy.network_policies: one entry of a map
  let assert [_] = wire.get_all(fields("pypi.org,example.com"), 5)
  let rule = fields("pypi.org,example.com") |> inner(5) |> inner(2)
  let assert Ok(endpoints) =
    wire.get_all(rule, 2) |> list.try_map(fn(bytes) { wire.read(bytes) })
  assert list.map(endpoints, fn(endpoint) {
      #(bit_array.to_string(wire.get_bytes(endpoint, 1)), endpoint |> rest)
    })
    == [#(Ok("pypi.org"), #(443, 1)), #(Ok("example.com"), #(443, 1))]
  assert rule |> inner(3) |> wire.get_bytes(1) == <<"/**":utf8>>
}

/// The port, and the mark without which a private address would be fine.
fn rest(endpoint: wire.Fields) -> #(Int, Int) {
  #(wire.get_number(endpoint, 2), wire.get_number(endpoint, 18))
}

pub fn a_new_list_changes_nothing_else_test() -> Nil {
  let without = fn(text) {
    list.filter(fields(text), fn(field) { field.0 != 5 })
  }
  assert without("") == without("pypi.org")
  assert list.length(without("")) == 3
}

pub fn only_a_private_host_may_have_a_private_address_test() -> Nil {
  let rule =
    fields("private:git.corp.example:8443,*.example.com")
    |> inner(5)
    |> inner(2)
  let assert Ok(endpoints) =
    wire.get_all(rule, 2) |> list.try_map(fn(bytes) { wire.read(bytes) })
  assert list.map(endpoints, fn(endpoint) {
      #(bit_array.to_string(wire.get_bytes(endpoint, 1)), endpoint |> rest)
    })
    == [
      #(Ok("git.corp.example"), #(8443, 0)),
      #(Ok("*.example.com"), #(443, 1)),
    ]
}
