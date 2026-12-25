//// The Kubernetes driver against a local HTTPS API. Each request waits for
//// the test to inspect it before the server can send the next answer.

import exception
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process.{type Pid, type Subject}
import gleam/http.{type Method, Delete, Get, Post}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mist
import sandbox/catalog
import sandbox/domain
import sandbox/kubernetes/api
import sandbox/kubernetes/driver
import sandbox/kubernetes/manifest
import sandbox/ports
import shellout
import simplifile

const pod_path = "pods/sandbox-a-1"

const claim_path = "persistentvolumeclaims/sandbox-a-1"

// Shortened responses from Kubernetes 1.32.1.
const pod =
  "{\"apiVersion\":\"v1\",\"kind\":\"Pod\",\"metadata\":{\"name\":\"sandbox-a-1\"},\"spec\":{\"containers\":[{\"securityContext\":{\"readOnlyRootFilesystem\":true}}]},\"status\":{\"phase\":\"Running\",\"containerStatuses\":[{\"ready\":true,\"state\":{\"running\":{}}}]}}"

const claim =
  "{\"apiVersion\":\"v1\",\"kind\":\"PersistentVolumeClaim\",\"metadata\":{\"name\":\"sandbox-a-1\"},\"status\":{\"phase\":\"Pending\"}}"

pub fn ready_pod_with_a_pending_claim_is_running_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  expect(server, Get, pod_path) |> answer(200, pod)
  expect(server, Get, claim_path) |> answer(200, claim)
  assert finish(server) == Ok(domain.Running)
}

pub fn a_pod_whose_disk_is_gone_was_made_with_nothing_test() -> Nil {
  let going = "{\"metadata\":{\"deletionTimestamp\":\"now\"}}"
  let gone = fn(exchange) { failure(exchange, 404, "NotFound", "no claim") }
  use #(answer_claim, expected) <- list.each([
    #(gone, None),
    #(answer(_, 200, going), None),
    #(answer(_, 200, claim), Some(catalog.Made(None, None))),
  ])
  use server <- exercise(fn(driver, name) { driver.made(name) })
  expect(server, Get, pod_path) |> answer(200, pod)
  expect(server, Get, claim_path) |> answer_claim
  assert finish(server) == Ok(expected)
}

pub fn awake_asks_for_the_pods_of_sandboxes_only_test() -> Nil {
  use server <- exercise(fn(driver, _) { driver.awake() })
  let assert Ok(exchange) = process.receive(server.seen, within: 4000)
  assert exchange.request.method == Get
  assert exchange.request.path == "/api/v1/namespaces/workloads/pods"
  assert exchange.request.query == Some("labelSelector=kumonren.dev/sandbox")
  answer(exchange, 200, "{\"kind\":\"PodList\",\"items\":[]}")
  assert finish(server) == Ok([])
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
  answer(exchange, 200, body)
  assert finish(server) |> result.map(option.map(_, domain.value)) == expected
}

pub fn a_forbidden_list_is_not_an_empty_one_test() -> Nil {
  use server <- exercise(fn(driver, _) { driver.awake() })
  let assert Ok(exchange) = process.receive(server.seen, within: 4000)
  failure(exchange, 403, "Forbidden", "cannot list pods")
  assert finish(server)
    == Error(ports.Refused("Kubernetes 403: cannot list pods"))
}

pub fn create_posts_the_claim_before_the_pod_test() -> Nil {
  use server <- exercise(fn(driver, name) {
    driver.create(name, None, catalog.Asked(None, None))
  })
  expect_post(server, "persistentvolumeclaims", "PersistentVolumeClaim")
  |> answer(201, claim)
  expect_post(server, "pods", "Pod") |> answer(201, pod)
  assert finish(server) == Ok(Nil)
}

pub fn another_caller_already_created_both_objects_test() -> Nil {
  use server <- exercise(fn(driver, name) {
    driver.create(name, None, catalog.Asked(None, None))
  })
  expect_post(server, "persistentvolumeclaims", "PersistentVolumeClaim")
  |> failure(409, "AlreadyExists", "claim already exists")
  expect_post(server, "pods", "Pod")
  |> failure(409, "AlreadyExists", "pod already exists")
  assert finish(server) == Ok(Nil)
}

pub fn neither_object_found_means_absent_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  expect(server, Get, pod_path) |> failure(404, "NotFound", "pod not found")
  expect(server, Get, claim_path) |> failure(404, "NotFound", "claim not found")
  assert finish(server) == Ok(domain.Absent)
}

pub fn removing_missing_objects_still_deletes_the_claim_last_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.remove(name) })
  expect(server, Delete, pod_path) |> failure(404, "NotFound", "pod not found")
  expect(server, Delete, claim_path)
  |> failure(404, "NotFound", "claim not found")
  assert finish(server) == Ok(Nil)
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
    driver.start(name, catalog.Asked(None, None))
  })
  expect_post(server, "pods", "Pod") |> failure(code, reason, message)
  assert finish(server) == Error(expected)
}

pub fn malformed_pod_is_not_an_absent_pod_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  expect(server, Get, pod_path) |> answer(200, "{\"kind\":")
  assert finish(server) == Error(ports.Refused("Kubernetes: unreadable pods"))
}

pub fn disconnect_after_receiving_the_pod_leaves_the_outcome_unknown_test() -> Nil {
  use server <- exercise(fn(driver, name) {
    driver.start(name, catalog.Asked(None, None))
  })
  let _ = expect_post(server, "pods", "Pod")
  process.send_exit(server.pid)
  let assert Error(ports.Unavailable("Kubernetes: " <> detail)) = finish(server)
  assert detail != "no answer in time"
}

pub fn silent_server_times_out_after_receiving_the_request_test() -> Nil {
  use server <- exercise(fn(driver, name) { driver.state(name) })
  let _ = expect(server, Get, pod_path)
  // Leave the connection open across the client's seven-second deadline.
  assert process.receive(server.result, within: 6000) == Error(Nil)
  assert finish(server)
    == Error(ports.Unavailable("Kubernetes: no answer in time"))
}

type Exchange {
  Exchange(request: Request(BitArray), reply: Subject(api.Answer))
}

type Server(a) {
  Server(pid: Pid, seen: Subject(Exchange), result: Subject(a))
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
  answer(exchange, code, json.to_string(status))
}

fn answer(exchange: Exchange, status: Int, body: String) -> Nil {
  process.send(exchange.reply, api.Answer(status, body))
}

fn finish(server: Server(a)) -> a {
  let assert Ok(result) = process.receive(server.result, within: 4000)
  assert process.receive(server.seen, within: 0) == Error(Nil)
  result
}

fn exercise(
  run: fn(ports.Driver, domain.Name) -> a,
  check: fn(Server(a)) -> Nil,
) -> Nil {
  let assert Ok(path) =
    shellout.command(
      run: "mktemp",
      with: ["-d", "build/kube.XXXXXXXX"],
      in: ".",
      opt: [],
    )
  let directory = string.trim(path)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = simplifile.delete(directory)
    Nil
  })
  credentials(directory)
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(server) =
    mist.new(fn(received) {
      let assert Ok(read) = mist.read_body(received, 100_000)
      let reply = process.call(seen, 12_000, Exchange(read, _))
      response.new(reply.status)
      |> response.set_header("content-type", "application/json")
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply.body)))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.with_tls(directory <> "/server.crt", directory <> "/server.key")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let stopped =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(server.pid), fn(_) {
      Nil
    })
  use <- exception.defer(fn() {
    process.send_exit(server.pid)
    let assert Ok(Nil) = process.selector_receive(stopped, within: 5000)
    Nil
  })
  let assert Ok(number) = process.receive(port, within: 5000)
  let api = api.Api("127.0.0.1", number, directory, "workloads")
  let settings =
    manifest.Settings(manifest.defaults(), "sandbox:1", 1024, 2, 3, None)
  let assert Ok(name) = domain.name("a-1")
  let result = process.new_subject()
  let proxy = driver.Proxy("127.0.0.1", 4750)
  process.spawn(fn() {
    process.send(result, run(driver.driver(api, settings, proxy), name))
  })
  check(Server(server.pid, seen, result))
}

fn credentials(directory: String) -> Nil {
  let certificate = fn(options) {
    let assert Ok(_) =
      shellout.command(
        run: "openssl",
        with: [
          "req",
          "-x509",
          "-newkey",
          "ec",
          "-pkeyopt",
          "ec_paramgen_curve:prime256v1",
          "-nodes",
          "-days",
          "1",
          ..options
        ],
        in: directory,
        opt: [],
      )
    Nil
  }
  certificate([
    "-subj", "/CN=Test CA", "-addext", "basicConstraints=critical,CA:TRUE",
    "-keyout", "ca.key", "-out", "ca.crt",
  ])
  certificate([
    "-CA", "ca.crt", "-CAkey", "ca.key", "-subj", "/CN=localhost", "-addext",
    "subjectAltName=IP:127.0.0.1,DNS:localhost", "-addext",
    "basicConstraints=critical,CA:FALSE", "-keyout", "server.key", "-out",
    "server.crt",
  ])
  let assert Ok(Nil) = simplifile.write(directory <> "/token", "test-token\n")
  Nil
}
