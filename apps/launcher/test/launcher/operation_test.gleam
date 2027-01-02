//// The router, a controllable driver and a hub speaking real HTTP.

import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/static_supervisor as supervisor
import identity
import launcher/keyed_get
import launcher/operation.{Allowance}
import launcher/operation_fixture.{type Event, Admit, Driver, Finish, Withdraw} as fixture
import launcher/replicas
import launcher/router.{type Context, Context}
import metrics
import sandbox
import wisp
import wisp/simulate

const output = sandbox.Output("text", 0, sandbox.Exited, sandbox.Whole)

fn driver(
  events: Subject(Event),
  action: String,
  value: a,
) -> Result(a, sandbox.Refusal) {
  process.send(events, Driver(action))
  Ok(value)
}

fn context(events: Subject(Event), admit: Int, finish: Int) -> Context {
  Context(
    counted: fn(work) { work() },
    token: fixture.token,
    hub_url: fixture.hub(events, admit, finish),
    gate: None,
    start: fn(_, _) { driver(events, "start", Nil) },
    stop: fn(_) { driver(events, "stop", Nil) },
    remove: fn(_) { driver(events, "remove", Nil) },
    state: fn(_) { driver(events, "state", sandbox.Running) },
    run: fn(_, _, _, _, _) {
      driver(events, "command", keyed_get.Answered(output))
    },
    resume: fn(_, _, _) { panic as "unexpected resume" },
    look: fn(_, _, _) { driver(events, "look", output) },
    diagnose: fn(_) { panic as "unexpected diagnose" },
    ready: fn() { driver(events, "state", Nil) },
  )
}

fn scoped(method: Method, path: String, proof: String) -> wisp.Request {
  let key = identity.sandbox_key(secret: fixture.token, name: "a-1")
  simulate.request(method, "/v1/sandboxes/a-1" <> path)
  |> simulate.header("authorization", "Bearer " <> key)
  |> simulate.header("x-kumonren-turn-id", "turn-" <> proof)
  |> simulate.header("x-kumonren-turn-token", proof)
}

fn call(context: Context, method: Method, path: String) -> Int {
  let request = scoped(method, path, "current")
  let request = case path {
    "/commands" ->
      simulate.json_body(
        request,
        json.object([
          #("command", json.string("ls")),
          #("timeout_seconds", json.int(5)),
        ]),
      )
    _ -> request
  }
  router.handle(request, context).status
}

pub fn a_delayed_stop_with_a_retired_claim_cannot_reach_the_driver_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, 409, 204)
  let retry = fn() {
    let request = scoped(Post, "/stop", "retired")
    assert router.handle(request, context).status == 401
    let assert Admit(id, "stop", "retired") = fixture.take(events)
    id
  }
  assert retry() != retry()
  assert process.receive(events, within: 0) == Error(Nil)
}

pub fn only_a_204_admits_and_an_ambiguous_admission_is_never_retried_test() -> Nil {
  use status <- list.each([200, 503])
  let events = process.new_subject()
  let context = context(events, status, 204)
  assert call(context, Post, "/commands") == 503
  let assert Admit(id, "command", "current") = fixture.take(events)
  // The driver was not called, so the launcher knows that nothing runs.
  assert fixture.take(events) == Withdraw(id, "command", "current")
  assert process.receive(events, within: 100) == Error(Nil)
}

/// Gives these answers one after another.
fn in_order(answers: List(Int)) -> fn() -> Int {
  let ready = process.new_subject()
  process.spawn(fn() {
    let questions = process.new_subject()
    process.send(ready, questions)
    use answer <- list.each(answers)
    let assert Ok(reply) = process.receive(questions, within: 20_000)
    process.send(reply, answer)
  })
  let questions = fixture.take(ready)
  fn() { process.call(questions, 2000, fn(reply) { reply }) }
}

/// Runs a command whose admission the hub answers with 503, and gives these
/// answers to its withdrawals. The last one ends the repeats.
fn withdraws(answers: List(Int)) -> Nil {
  let events = process.new_subject()
  let hub_url = fixture.hub_that_withdraws(events, 503, 204, in_order(answers))
  let context = Context(..context(events, 503, 204), hub_url:)
  assert call(context, Post, "/commands") == 503
  let assert Admit(id, "command", "current") = fixture.take(events)
  list.each(answers, fn(_) {
    assert process.receive(events, within: 5000)
      == Ok(Withdraw(id, "command", "current"))
  })
  assert process.receive(events, within: 1500) == Error(Nil)
}

pub fn the_launcher_repeats_a_withdrawal_until_the_hub_answers_test() -> Nil {
  withdraws([503, 500, 204])
}

pub fn an_old_hub_without_withdrawals_is_not_asked_again_test() -> Nil {
  withdraws([404])
}

pub fn a_refused_withdrawal_is_not_repeated_test() -> Nil {
  withdraws([409])
}

pub fn the_command_is_parsed_before_admission_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, 204, 204)
  let request =
    scoped(Post, "/commands", "current") |> simulate.json_body(json.object([]))
  assert router.handle(request, context).status == 422
  assert process.receive(events, within: 0) == Error(Nil)
}

pub fn a_finished_operation_releases_its_own_id_test() -> Nil {
  let events = process.new_subject()
  let context = context(events, 204, 204)
  use #(method, path, action, status) <- list.each([
    #(Get, "", "state", 200),
    #(Put, "", "start", 204),
    #(Post, "/commands", "command", 200),
  ])
  assert call(context, method, path) == status
  let assert Admit(id, given, "current") = fixture.take(events)
  assert given == action
  assert fixture.take(events) == Driver(action)
  assert fixture.take(events) == Finish(id)
}

/// Runs a command whose end the hub answers like this, one after another. The
/// last answer ends the repeats.
fn reports_its_end(answers: List(Int)) -> Nil {
  let events = process.new_subject()
  let tally = metrics.tally()
  let assert Ok(_) =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(metrics.supervised(tally))
    |> supervisor.start
  let context =
    Context(
      ..context(events, 204, 204),
      hub_url: fixture.hub_that_finishes(events, in_order(answers)),
      counted: replicas.counted(tally, _),
    )
  // The result is known, whatever the hub says about the end.
  assert call(context, Post, "/commands") == 200
  let assert Admit(id, "command", "current") = fixture.take(events)
  assert fixture.take(events) == Driver("command")
  list.index_map(answers, fn(_, earlier) {
    // A launcher that stops waits for a report that was not taken yet.
    assert earlier == 0 || metrics.read(tally) == dict.from_list([#("open", 1)])
    assert process.receive(events, within: 5000) == Ok(Finish(id))
  })
  assert process.receive(events, within: 1500) == Error(Nil)
  assert metrics.read(tally) == dict.from_list([#("open", 0)])
}

pub fn the_launcher_repeats_the_end_of_a_command_until_the_hub_answers_test() -> Nil {
  reports_its_end([503, 500, 204])
}

pub fn an_end_that_the_hub_knows_already_is_not_repeated_test() -> Nil {
  reports_its_end([503, 409])
}

pub fn a_slow_start_then_success_leaves_no_hold_for_the_next_session_test() -> Nil {
  let events = process.new_subject()
  let ready = context(events, 204, 204)
  let changing = Context(..ready, start: fn(_, _) { Error(sandbox.NotReady) })
  let retry = router.handle(scoped(Put, "", "current"), changing)
  assert retry.status == 503
  assert simulate.read_body(retry) == "{\"error\":\"not_ready\"}"
  assert call(ready, Put, "") == 204

  // A successful retry only finishes its own ID. Both must be settled
  // before the hub can grant the sandbox to another session.
  let assert Admit(first, "start", "current") = fixture.take(events)
  assert fixture.take(events) == Finish(first)
  let assert Admit(second, "start", "current") = fixture.take(events)
  assert second != first
  assert fixture.take(events) == Driver("start")
  assert fixture.take(events) == Finish(second)

  assert router.handle(scoped(Put, "", "next"), ready).status == 204
  let assert Admit(next, "start", "next") = fixture.take(events)
  assert fixture.take(events) == Driver("start")
  assert fixture.take(events) == Finish(next)
}

pub fn an_uncertain_start_or_stop_stays_held_even_after_another_state_read_test() -> Nil {
  let events = process.new_subject()
  let lost = fn(_) { Error(sandbox.Unavailable("lost")) }
  let context =
    Context(
      ..context(events, 204, 204),
      start: fn(name, _) { lost(name) },
      stop: lost,
      state: fn(_) { Ok(sandbox.Stopped) },
    )
  assert call(context, Put, "") == 503
  let assert Admit(_, "start", "current") = fixture.take(events)
  assert call(context, Post, "/stop") == 503
  let assert Admit(_, "stop", "current") = fixture.take(events)
  assert call(context, Get, "") == 200
  let assert Admit(id, "state", "current") = fixture.take(events)
  assert fixture.take(events) == Finish(id)
  assert process.receive(events, within: 0) == Error(Nil)
}

fn blocked(
  context: Context,
  started: Subject(Subject(Result(keyed_get.Outcome, sandbox.Refusal))),
) -> Context {
  Context(..context, run: fn(_, _, _, _, _) {
    let reply = process.new_subject()
    process.send(started, reply)
    fixture.take(reply)
  })
}

pub fn losing_the_engine_connection_does_not_lose_a_live_command_test() -> Nil {
  let events = process.new_subject()
  let started = process.new_subject()
  let context = blocked(context(events, 204, 204), started)
  let connection =
    process.spawn_unlinked(fn() { call(context, Post, "/commands") })
  let reply = fixture.take(started)
  process.kill(connection)
  let assert Admit(id, "command", "current") = fixture.take(events)
  assert process.receive(events, within: 0) == Error(Nil)
  process.send(reply, Ok(keyed_get.Answered(output)))
  assert fixture.take(events) == Finish(id)
}

pub fn a_dead_driver_leaves_its_admission_held_and_admin_access_independent_test() -> Nil {
  let events = process.new_subject()
  let started = process.new_subject()
  let answered = process.new_subject()
  let context = context(events, 204, 204)
  process.spawn(fn() {
    process.send(answered, call(blocked(context, started), Post, "/commands"))
  })
  let assert Ok(driver) = process.subject_owner(fixture.take(started))
  let assert Admit(_, "command", "current") = fixture.take(events)
  process.kill(driver)
  assert fixture.take(answered) == 503

  let ready = simulate.request(Get, "/readyz")
  assert router.handle(ready, context).status == 200
  assert fixture.take(events) == Driver("state")
  let admin =
    simulate.request(Post, "/v1/sandboxes/a-1/stop")
    |> simulate.header("authorization", "Bearer " <> fixture.token)
  assert router.handle(admin, context).status == 204
  assert fixture.take(events) == Driver("stop")
  assert process.receive(events, within: 0) == Error(Nil)
}

pub fn a_command_that_did_not_run_can_be_followed_by_a_start_test() -> Nil {
  let events = process.new_subject()
  let context =
    Context(..context(events, 204, 204), run: fn(_, _, _, _, _) {
      Error(sandbox.NotRunning)
    })
  assert call(context, Post, "/commands") == 409
  let assert Admit(command, "command", "current") = fixture.take(events)
  assert fixture.take(events) == Finish(command)
  assert call(context, Put, "") == 204
  let assert Admit(start, "start", "current") = fixture.take(events)
  assert fixture.take(events) == Driver("start")
  assert fixture.take(events) == Finish(start)
}

pub fn parallel_commands_and_stop_wait_for_their_own_quiescence_test() -> Nil {
  let events = process.new_subject()
  let started = process.new_subject()
  let observed = process.new_subject()
  let answered = process.new_subject()
  let context =
    Context(..context(events, 204, 204), state: fn(_) {
      let reply = process.new_subject()
      process.send(observed, reply)
      fixture.take(reply)
    })
  process.spawn(fn() {
    process.send(answered, call(blocked(context, started), Post, "/commands"))
  })
  let command = fixture.take(started)
  let assert Admit(first, "command", "current") = fixture.take(events)
  assert call(context, Post, "/commands") == 200
  let assert Admit(second, "command", "current") = fixture.take(events)
  assert first != second
  assert fixture.take(events) == Driver("command")
  assert fixture.take(events) == Finish(second)

  // Stop returns on acceptance. Only its own operation can finish here.
  assert call(context, Post, "/stop") == 204
  let assert Admit(stop, "stop", "current") = fixture.take(events)
  assert fixture.take(events) == Driver("stop")
  process.send(fixture.take(observed), Ok(sandbox.Changing))
  let stopped = fixture.take(observed)
  assert process.receive(events, within: 0) == Error(Nil)
  process.send(stopped, Ok(sandbox.Stopped))
  assert fixture.take(events) == Finish(stop)

  // Even an interrupted command needs its own observation *after* it returns.
  process.send(command, Error(sandbox.Unavailable("interrupted")))
  assert fixture.take(answered) == 503
  process.send(fixture.take(observed), Ok(sandbox.Running))
  let absent = fixture.take(observed)
  assert process.receive(events, within: 0) == Error(Nil)
  process.send(absent, Ok(sandbox.Absent))
  assert fixture.take(events) == Finish(first)
}

pub fn the_hosts_of_the_hub_reach_the_driver_test() -> Nil {
  let events = process.new_subject()
  let given = process.new_subject()
  let url =
    fixture.hub_answering(
      events,
      200,
      204,
      "{\"hosts\":[\"mirror.example.com\"]}",
    )
  let base = context(events, 204, 204)
  let context =
    Context(..base, hub_url: url, run: fn(_, _, _, allowed, _) {
      process.send(given, allowed)
      Ok(keyed_get.Answered(output))
    })
  assert call(context, Post, "/commands") == 200
  assert fixture.take(given)
    == Allowance(Some(["mirror.example.com"]), None, None)
}

pub fn the_image_and_size_of_the_agent_reach_the_driver_test() -> Nil {
  let events = process.new_subject()
  let given = process.new_subject()
  let body = "{\"image\":\"data\",\"size\":\"large\"}"
  let url = fixture.hub_answering(events, 200, 204, body)
  let base = context(events, 204, 204)
  let context =
    Context(..base, hub_url: url, run: fn(_, _, _, allowed, _) {
      process.send(given, allowed)
      Error(sandbox.OtherImage)
    })
  assert call(context, Post, "/commands") == 422
  assert fixture.take(given) == Allowance(None, Some("data"), Some("large"))
  // Nothing ran, so the admission is over.
  let assert Admit(..) = fixture.take(events)
  let assert Finish(_) = fixture.take(events)
  Nil
}
