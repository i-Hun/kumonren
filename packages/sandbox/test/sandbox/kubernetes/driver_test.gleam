//// The Kubernetes driver against the API of `api_server`.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{type Method, Delete, Get, Post}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import sandbox/domain
import sandbox/kubernetes/api_server.{type Exchange, type Server}
import sandbox/kubernetes/driver
import sandbox/kubernetes/manifest
import sandbox/ports

const pod_path = "pods/sandbox-a-1"

const claim_path = "persistentvolumeclaims/sandbox-a-1"

// Shortened responses from Kubernetes 1.32.1.
const pod =
  "{\"apiVersion\":\"v1\",\"kind\":\"Pod\",\"metadata\":{\"name\":\"sandbox-a-1\"},\"spec\":{\"containers\":[{\"securityContext\":{\"readOnlyRootFilesystem\":true}}]},\"status\":{\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":true,\"state\":{\"running\":{}}}]}}"

const claim =
  "{\"apiVersion\":\"v1\",\"kind\":\"PersistentVolumeClaim\",\"metadata\":{\"name\":\"sandbox-a-1\"},\"status\":{\"phase\":\"Pending\"}}"

pub fn ready_pod_with_a_pending_claim_is_running_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  expect(server, Get, pod_path) |> api_server.answer(200, pod)
  expect(server, Get, claim_path) |> api_server.answer(200, claim)
  assert api_server.finish(server) == Ok(domain.Running)
}

pub fn a_pod_whose_disk_is_gone_was_made_with_nothing_test() -> Nil {
  let going = "{\"metadata\":{\"deletionTimestamp\":\"now\"}}"
  let gone = fn(exchange) { failure(exchange, 404, "NotFound", "no claim") }
  use #(answer_claim, expected) <- list.each([
    #(gone, None),
    #(api_server.answer(_, 200, going), None),
    #(api_server.answer(_, 200, claim), Some(domain.Made(None, None))),
  ])
  use server <- exercise(fn(driver, name) { driver.made(name) })
  expect(server, Get, pod_path) |> api_server.answer(200, pod)
  expect(server, Get, claim_path) |> answer_claim
  assert api_server.finish(server) == Ok(expected)
}

pub fn awake_asks_for_the_pods_of_sandboxes_only_test() -> Nil {
  use server <- exercise(fn(driver, _) { driver.awake() })
  let assert Ok(exchange) = process.receive(server.seen, within: 4000)
  assert exchange.request.method == Get
  assert exchange.request.path == "/api/v1/namespaces/workloads/pods"
  assert exchange.request.query == Some("labelSelector=kumonren.dev/sandbox")
  api_server.answer(exchange, 200, "{\"kind\":\"PodList\",\"items\":[]}")
  assert api_server.finish(server) == Ok([])
}

pub fn the_sandbox_at_an_address_is_the_one_pod_that_has_it_test() -> Nil {
  let found = fn(name) {
    "{\"metadata\":{\"name\":\"sandbox-"
    <> name
    <> "\",\"labels\":{\"kumonren.dev/sandbox\":\""
    <> name
    <> "\"}}}"
  }
  let list = fn(items) {
    "{\"kind\":\"PodList\",\"items\":[" <> string.join(items, ",") <> "]}"
  }
  let unreadable = ports.Refused("Kubernetes: unreadable list of pods")
  use #(body, expected) <- list.each([
    #(list([found("a-1")]), Ok(Some("a-1"))),
    #(list([]), Ok(None)),
    #(list([found("a-1"), found("b-2")]), Ok(None)),
    #("{}", Error(unreadable)),
  ])
  use server <- exercise(fn(driver, _) { driver.at("10.1.2.3") })
  let assert Ok(exchange) = process.receive(server.seen, within: 4000)
  assert exchange.request.path == "/api/v1/namespaces/workloads/pods"
  assert exchange.request.query
    == Some(
      "labelSelector=kumonren.dev/sandbox&fieldSelector=status.podIP%3D10.1.2.3",
    )
  api_server.answer(exchange, 200, body)
  assert api_server.finish(server) |> result.map(option.map(_, domain.value))
    == expected
}

pub fn a_forbidden_list_is_not_an_empty_one_test() -> Nil {
  use server <- exercise(fn(driver, _) { driver.awake() })
  let assert Ok(exchange) = process.receive(server.seen, within: 4000)
  failure(exchange, 403, "Forbidden", "cannot list pods")
  assert api_server.finish(server)
    == Error(ports.Refused("Kubernetes 403: cannot list pods"))
}

pub fn create_posts_the_claim_before_the_pod_test() -> Nil {
  use server <- exercise(fn(driver, name) {
    driver.create(name, None, domain.Asked(None, None))
  })
  expect_post(server, "persistentvolumeclaims", "PersistentVolumeClaim")
  |> api_server.answer(201, claim)
  expect_post(server, "pods", "Pod") |> api_server.answer(201, pod)
  assert api_server.finish(server) == Ok(Nil)
}

pub fn another_caller_already_created_both_objects_test() -> Nil {
  use server <- exercise(fn(driver, name) {
    driver.create(name, None, domain.Asked(None, None))
  })
  expect_post(server, "persistentvolumeclaims", "PersistentVolumeClaim")
  |> failure(409, "AlreadyExists", "claim already exists")
  expect_post(server, "pods", "Pod")
  |> failure(409, "AlreadyExists", "pod already exists")
  assert api_server.finish(server) == Ok(Nil)
}

pub fn neither_object_found_means_absent_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  expect(server, Get, pod_path) |> failure(404, "NotFound", "pod not found")
  expect(server, Get, claim_path) |> failure(404, "NotFound", "claim not found")
  assert api_server.finish(server) == Ok(domain.Absent)
}

pub fn removing_missing_objects_still_deletes_the_claim_last_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.remove(name) })
  expect(server, Delete, pod_path) |> failure(404, "NotFound", "pod not found")
  expect(server, Delete, claim_path)
  |> failure(404, "NotFound", "claim not found")
  assert api_server.finish(server) == Ok(Nil)
}

pub fn rejected_pods_keep_the_status_and_message_test() -> Nil {
  use #(code, reason, message, expected) <- list.each([
    #(
      401,
      "Unauthorized",
      "Unauthorized",
      ports.Refused("Kubernetes 401: Unauthorized"),
    ),
    #(
      403,
      "Forbidden",
      "cannot create pods",
      ports.Refused("Kubernetes 403: cannot create pods"),
    ),
    #(
      422,
      "Invalid",
      "spec.containers: Required value",
      ports.Refused("Kubernetes 422: spec.containers: Required value"),
    ),
    #(
      429,
      "TooManyRequests",
      "eviction would violate the disruption budget",
      ports.Unavailable(
        "Kubernetes 429: eviction would violate the disruption budget",
      ),
    ),
    #(
      500,
      "InternalError",
      "failed calling webhook",
      ports.Unavailable("Kubernetes 500: failed calling webhook"),
    ),
  ])
  use server <- exercise(fn(driver, name) {
    driver.start(name, domain.Asked(None, None))
  })
  expect_post(server, "pods", "Pod") |> failure(code, reason, message)
  assert api_server.finish(server) == Error(expected)
}

pub fn malformed_pod_is_not_an_absent_pod_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  expect(server, Get, pod_path) |> api_server.answer(200, "{\"kind\":")
  assert api_server.finish(server)
    == Error(ports.Refused("Kubernetes: unreadable pods"))
}

pub fn disconnect_after_receiving_the_pod_leaves_the_outcome_unknown_test() -> Nil {
  use server <- exercise(fn(driver, name) {
    driver.start(name, domain.Asked(None, None))
  })
  let _ = expect_post(server, "pods", "Pod")
  process.send_exit(server.pid)
  let assert Error(ports.Unavailable("Kubernetes: " <> detail)) =
    api_server.finish(server)
  assert detail != "no answer in time"
}

pub fn silent_server_times_out_after_receiving_the_request_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  let _ = expect(server, Get, pod_path)
  // Leave the connection open across the client's seven-second deadline.
  assert process.receive(server.result, within: 6000) == Error(Nil)
  assert api_server.finish(server)
    == Error(ports.Unavailable("Kubernetes: no answer in time"))
}

fn expect(server: Server(a), method: Method, path: String) -> Exchange {
  let assert Ok(exchange) = process.receive(server.seen, within: 4000)
  let sent = exchange.request
  assert sent.method == method
  assert sent.path == "/api/v1/namespaces/workloads/" <> path
  assert sent.query == None
  assert request.get_header(sent, "authorization") == Ok("Bearer test-token")
  assert request.get_header(sent, "content-type") == Ok("application/json")
  exchange
}

fn expect_post(server: Server(a), path: String, kind: String) -> Exchange {
  let exchange = expect(server, Post, path)
  let identity = {
    use version <- decode.field("apiVersion", decode.string)
    use kind <- decode.field("kind", decode.string)
    use name <- decode.subfield(["metadata", "name"], decode.string)
    use label <- decode.subfield(
      ["metadata", "labels", "kumonren.dev/sandbox"],
      decode.string,
    )
    decode.success(#(version, kind, name, label))
  }
  assert json.parse_bits(exchange.request.body, identity)
    == Ok(#("v1", kind, "sandbox-a-1", "a-1"))
  exchange
}

fn failure(
  exchange: Exchange,
  code: Int,
  reason: String,
  message: String,
) -> Nil {
  let status =
    json.object([
      #("apiVersion", json.string("v1")),
      #("kind", json.string("Status")),
      #("metadata", json.object([])),
      #("status", json.string("Failure")),
      #("message", json.string(message)),
      #("reason", json.string(reason)),
      #("code", json.int(code)),
    ])
  api_server.answer(exchange, code, json.to_string(status))
}

fn exercise(
  run: fn(ports.Driver, domain.Name) -> a,
  check: fn(Server(a)) -> Nil,
) -> Nil {
  let settings =
    manifest.Settings(manifest.defaults(), "sandbox:1", 1024, 2, 3, None)
  let assert Ok(name) = domain.name("a-1")
  let proxy = driver.Proxy("127.0.0.1", 4750)
  api_server.exercise(
    fn(api) { run(driver.driver(api, settings, proxy), name) },
    check,
  )
}
