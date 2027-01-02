import gleam/erlang/process.{type Subject}
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import identity
import launcher/hosts
import launcher/keyed_get
import launcher/operation.{type Allowance}
import launcher/router.{type Context, Context}
import sandbox.{type Refusal, Output}
import wisp/simulate

const token = "test-only-test-only-test-only-00"

fn context(outcome: Result(Nil, Refusal)) -> Context {
  let answer = fn(_) { outcome }
  let run = fn(name, command, seconds) {
    assert #(name, command, seconds) == #("a-1", "ls", 5)
    case outcome {
      Ok(Nil) -> Ok(Output("text", 1, sandbox.Exited, sandbox.Cut))
      Error(refusal) -> Error(refusal)
    }
  }
  Context(
    counted: fn(work) { work() },
    start: fn(_, _) { outcome },
    stop: answer,
    remove: answer,
    state: fn(_) { Ok(sandbox.Absent) },
    run: fn(name, command, seconds, _, _) {
      run(name, command, seconds) |> result.map(keyed_get.Answered)
    },
    resume: fn(_, _, _) { panic as "unexpected resume" },
    look: run,
    diagnose: fn(_) { Ok(json.object([#("state", json.string("absent"))])) },
    ready: fn() { Ok(Nil) },
    token:,
    hub_url: "http://127.0.0.1:1",
    gate: None,
  )
}

fn call_in(
  context: Context,
  given: String,
  method: Method,
  path: String,
) -> #(Int, String) {
  let body =
    json.object([
      #("command", json.string("ls")),
      #("timeout_seconds", json.int(5)),
    ])
  let request =
    simulate.request(method, "/v1/sandboxes/a-1" <> path)
    |> simulate.header("authorization", "Bearer " <> given)
  // A start has no command; only a POST does.
  let request = case method {
    Post -> simulate.json_body(request, body)
    _ -> request
  }
  let response = router.handle(request, context)
  #(response.status, simulate.read_body(response))
}

fn call_as(
  given: String,
  method: Method,
  path: String,
  outcome: Result(Nil, Refusal),
) -> #(Int, String) {
  call_in(context(outcome), given, method, path)
}

fn call(method: Method, path: String) -> #(Int, String) {
  call_as(token, method, path, Ok(Nil))
}

pub fn every_operation_has_an_answer_test() -> Nil {
  assert call(Put, "") == #(204, "")
  assert call(Get, "") == #(200, "{\"state\":\"absent\"}")
  assert call(Post, "/stop") == #(204, "")
  assert call(Delete, "") == #(204, "")
  assert call(Post, "/commands")
    == #(
      200,
      "{\"exit_code\":1,\"timed_out\":false,\"cut\":true,\"output\":\"text\"}",
    )
}

pub fn a_start_may_name_the_hosts_and_so_reach_fewer_test() -> Nil {
  let given = process.new_subject()
  let context =
    Context(..context(Ok(Nil)), start: fn(_, allowed) {
      process.send(given, allowed)
      Ok(Nil)
    })
  let put = fn(body) {
    simulate.request(Put, "/v1/sandboxes/a-1")
    |> simulate.header("authorization", "Bearer " <> token)
    |> simulate.string_body(body)
    |> router.handle(context)
  }

  assert put("{\"hosts\":[]}").status == 204
  assert process.receive(given, 0)
    == Ok(operation.Allowance(Some([]), None, None))
  assert put("").status == 204
  assert process.receive(given, 0) == Ok(operation.anything())
  // What cannot be read must not start a sandbox that reaches every host.
  assert put("{\"hosts\":1}").status == 422
  assert put("{}").status == 422
  assert process.receive(given, 0) == Error(Nil)
}

pub fn a_look_leaves_the_hosts_of_a_background_command_in_force_test() -> Nil {
  let book = hosts.new()
  let assert Ok(_) = hosts.start(book)
  let allowed = Some(["mirror.example.com"])
  let assert Ok(Nil) =
    hosts.start_with(book, "a-1", allowed, busy: Nil, start: fn(_) { Ok(Nil) })
  let base = context(Ok(Nil))
  let context =
    Context(
      ..base,
      run: fn(name, command, seconds, allowance: Allowance, review) {
        hosts.with(
          book,
          name,
          allowance.hosts,
          busy: sandbox.NotRunning,
          give: fn(_) { Ok(Nil) },
          work: fn() { base.run(name, command, seconds, allowance, review) },
        )
      },
    )
  assert call_in(context, token, Post, "/looks") == call(Post, "/commands")
  assert hosts.current(book, "a-1") == Ok(allowed)
}

pub fn a_look_does_not_start_a_stopped_sandbox_test() -> Nil {
  let context =
    Context(..context(Error(sandbox.NotRunning)), start: fn(_, _) {
      panic as "started a stopped sandbox"
    })
  assert call_in(context, token, Post, "/looks")
    == #(409, "{\"error\":\"not_running\"}")
}

pub fn wrong_token_is_refused_test() -> Nil {
  assert call_as("other", Post, "/commands", Ok(Nil))
    == #(401, "{\"error\":\"unauthorized\"}")
}

pub fn unknown_paths_are_refused_test() -> Nil {
  assert call(Post, "").0 == 405
  assert call(Get, "/commands").0 == 404
  assert call(Post, "/commands/1").0 == 404
}

pub fn refusals_keep_details_inside_test() -> Nil {
  assert call_as(token, Put, "", Error(sandbox.Failed("socket path")))
    == #(500, "{\"error\":\"internal\"}")
  assert call_as(token, Post, "/commands", Error(sandbox.NotRunning))
    == #(409, "{\"error\":\"not_running\"}")
  assert call_as(token, Post, "/commands", Error(sandbox.Unavailable("lost")))
    == #(503, "{\"error\":\"outcome_unknown\"}")
}

/// Whether a request carries the header of a proof that belongs to its key.
type Proof {
  WithProof
  WithoutProof
}

/// The answer to a request about `name`, and how often it reached the driver.
fn call_with_key(
  key: String,
  method: Method,
  name: String,
  path: String,
  proof: Proof,
) -> #(Int, Int) {
  let reached = process.new_subject()
  let answer = fn(given) {
    assert given == name
    process.send(reached, Nil)
    Ok(Nil)
  }
  let run = fn(name, _, _) {
    let _ = answer(name)
    Ok(Output("text", 0, sandbox.Exited, sandbox.Whole))
  }
  let context =
    Context(
      counted: fn(work) { work() },
      start: fn(name, _) { answer(name) },
      stop: answer,
      remove: answer,
      state: fn(name) {
        let _ = answer(name)
        Ok(sandbox.Running)
      },
      run: fn(name, command, seconds, _, _) {
        run(name, command, seconds) |> result.map(keyed_get.Answered)
      },
      resume: fn(_, _, _) { panic as "unexpected resume" },
      look: run,
      diagnose: fn(_) { Ok(json.object([#("state", json.string("absent"))])) },
      ready: fn() { Ok(Nil) },
      token:,
      hub_url: "http://127.0.0.1:1",
      gate: None,
    )
  let body =
    json.object([
      #("command", json.string("ls")),
      #("timeout_seconds", json.int(5)),
    ])
  let request =
    simulate.request(method, "/v1/sandboxes/" <> name <> path)
    |> simulate.header("authorization", "Bearer " <> key)
    |> simulate.json_body(body)
  let request = case proof {
    WithoutProof -> request
    WithProof ->
      request
      |> simulate.header("x-kumonren-turn-id", "turn-a")
      |> simulate.header("x-kumonren-turn-token", "current")
  }
  let response = router.handle(request, context)
  #(response.status, count(reached))
}

fn count(reached: Subject(Nil)) -> Int {
  case process.receive(reached, within: 0) {
    Ok(Nil) -> 1 + count(reached)
    Error(Nil) -> 0
  }
}

const with_a_key = [
  #(Put, ""),
  #(Get, ""),
  #(Post, "/stop"),
  #(Post, "/commands"),
]

pub fn the_key_of_a_sandbox_alone_is_not_a_claim_test() -> Nil {
  let key = identity.sandbox_key(secret: token, name: "a-1")
  use #(method, path) <- list.each(with_a_key)
  assert call_with_key(key, method, "a-1", path, WithoutProof) == #(401, 0)
}

pub fn the_key_of_a_sandbox_opens_no_other_test() -> Nil {
  let key = identity.sandbox_key(secret: token, name: "a-1")
  use #(method, path) <- list.each([#(Delete, ""), ..with_a_key])
  assert call_with_key(key, method, "b-1", path, WithProof) == #(401, 0)
}

pub fn a_keyed_resume_requires_scoped_turn_access_test() -> Nil {
  let response =
    simulate.request(Post, "/v1/sandboxes/a-1/keyed-resume")
    |> simulate.header("authorization", "Bearer " <> token)
    |> simulate.json_body(json.object([#("call_id", json.string("call-a"))]))
    |> router.handle(context(Ok(Nil)))
  assert response.status == 401
}

pub fn a_turn_cannot_look_even_in_its_own_sandbox_test() -> Nil {
  let key = identity.sandbox_key(secret: token, name: "a-1")
  assert call_with_key(key, Post, "a-1", "/looks", WithProof) == #(401, 0)
}

pub fn the_key_of_a_sandbox_does_not_remove_it_test() -> Nil {
  let key = identity.sandbox_key(secret: token, name: "a-1")
  assert call_with_key(key, Delete, "a-1", "", WithProof) == #(401, 0)
  assert call_with_key(token, Delete, "a-1", "", WithoutProof) == #(204, 1)
}

/// Only the hub asks how a sandbox ran or ended.
pub fn diagnostics_are_for_the_hub_only_test() -> Nil {
  let hub = context(Ok(Nil))
  assert call_in(hub, token, Get, "/diagnostics")
    == #(200, "{\"state\":\"absent\"}")
  assert call_in(hub, "wrong", Get, "/diagnostics").0 == 401
  let sandbox_key = identity.sandbox_key(secret: token, name: "a-1")
  assert call_in(hub, sandbox_key, Get, "/diagnostics").0 == 401
}

/// What runs the sandboxes may quote a program: none of it is answered.
pub fn a_look_that_fails_tells_its_kind_only_test() -> Nil {
  let words = "Kubernetes 403: kumonren-secret-marker"
  let failing = fn(refusal) {
    Context(..context(Ok(Nil)), diagnose: fn(_) { Error(refusal) })
  }
  assert call_in(failing(sandbox.Failed(words)), token, Get, "/diagnostics")
    == #(500, "{\"error\":\"internal\"}")
  assert call_in(
      failing(sandbox.Unavailable(words)),
      token,
      Get,
      "/diagnostics",
    )
    == #(503, "{\"error\":\"outcome_unknown\"}")
}
