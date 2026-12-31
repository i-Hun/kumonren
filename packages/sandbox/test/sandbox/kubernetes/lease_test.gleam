import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{type Method, Get, Patch, Post, Put}
import gleam/http/request
import gleam/json
import gleam/option.{None, Some}
import sandbox/kubernetes/api_server.{type Exchange, type Server}
import sandbox/kubernetes/lease.{type Cluster, Seen, Unclear}

const leases = "/apis/coordination.k8s.io/v1/namespaces/workloads/leases"

const held =
  "{\"metadata\":{\"name\":\"l\",\"resourceVersion\":\"7\"},\"spec\":{\"holderIdentity\":\"a\",\"leaseDurationSeconds\":15}}"

fn exercise(run: fn(Cluster) -> a, check: fn(Server(a)) -> Nil) -> Nil {
  api_server.exercise(
    fn(api) { run(lease.cluster(api, "l", 15, fn() { "now" })) },
    check,
  )
}

fn expect(server: Server(a), method: Method, path: String) -> Exchange {
  let assert Ok(exchange) = process.receive(server.seen, within: 4000)
  assert exchange.request.method == method
  assert exchange.request.path == path
  exchange
}

pub fn a_lease_is_read_with_its_version_test() -> Nil {
  use server <- exercise(fn(cluster) { cluster.read() })
  expect(server, Get, leases <> "/l") |> api_server.answer(200, held)
  assert api_server.finish(server) == Ok(Some(Seen("7", "a", "")))
}

pub fn no_lease_and_no_right_are_not_the_same_test() -> Nil {
  {
    use server <- exercise(fn(cluster) { cluster.read() })
    expect(server, Get, leases <> "/l") |> api_server.answer(404, "{}")
    assert api_server.finish(server) == Ok(None)
  }
  use server <- exercise(fn(cluster) { cluster.read() })
  expect(server, Get, leases <> "/l") |> api_server.answer(403, "{}")
  assert api_server.finish(server) == Error(Unclear)
}

pub fn the_first_write_makes_the_lease_test() -> Nil {
  use server <- exercise(fn(cluster) { cluster.write(None, "a", "") })
  expect(server, Post, leases) |> api_server.answer(201, held)
  assert api_server.finish(server) == Ok(Seen("7", "a", ""))
}

pub fn a_write_names_the_version_that_it_replaces_test() -> Nil {
  use server <- exercise(fn(cluster) {
    cluster.write(Some(Seen("6", "", "")), "a", "")
  })
  let exchange = expect(server, Put, leases <> "/l")
  let written = {
    use version <- decode.subfield(
      ["metadata", "resourceVersion"],
      decode.string,
    )
    use holder <- decode.subfield(["spec", "holderIdentity"], decode.string)
    use now <- decode.subfield(["spec", "renewTime"], decode.string)
    decode.success(#(version, holder, now))
  }
  assert json.parse_bits(exchange.request.body, written)
    == Ok(#("6", "a", "now"))
  api_server.answer(exchange, 409, "{}")
  assert api_server.finish(server) == Error(Unclear)
}

pub fn a_release_carries_its_note_test() -> Nil {
  use server <- exercise(fn(cluster) {
    cluster.write(Some(Seen("6", "a", "")), "", "read me")
  })
  let exchange = expect(server, Put, leases <> "/l")
  // Kubernetes gives back what was written.
  api_server.answer(exchange, 200, {
    let assert Ok(written) = bit_array.to_string(exchange.request.body)
    written
  })
  assert api_server.finish(server) == Ok(Seen("6", "", "read me"))
}

pub fn the_label_of_a_pod_that_is_gone_is_gone_test() -> Nil {
  use server <- exercise(fn(cluster) { cluster.mark("a", False) })
  let exchange = expect(server, Patch, "/api/v1/namespaces/workloads/pods/a")
  assert request.get_header(exchange.request, "content-type")
    == Ok("application/merge-patch+json")
  assert exchange.request.body
    == <<"{\"metadata\":{\"labels\":{\"kumonren.dev/active\":null}}}":utf8>>
  api_server.answer(exchange, 404, "{}")
  assert api_server.finish(server) == Ok(Nil)
}
