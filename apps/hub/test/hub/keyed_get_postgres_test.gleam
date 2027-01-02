import audit
import egress
import exception
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/action_log_support
import hub/agent_support
import hub/context.{Context}
import hub/history_wire
import hub/keyed_get.{Client}
import hub/keyed_get_support as fixture
import hub/support
import identity
import people
import session_sandboxes

pub fn silence_during_a_lost_callback_does_not_release_the_sandbox_test() -> Nil {
  use hub, name, turn, _ <- fixture.personal
  let id = fixture.admit(hub, name, turn, "command")
  let paused = process.new_subject()
  let done = process.new_subject()
  let client =
    Client(..hub.keyed_get, resolve: fn(host) {
      let resume = process.new_subject()
      process.send(paused, resume)
      let assert Ok(Nil) = process.receive(resume, 5000)
      hub.keyed_get.resolve(host)
    })
  let waiting = Context(..hub, keyed_get: client)
  process.spawn(fn() {
    process.send(
      done,
      fixture.callback(
        waiting,
        fixture.launcher,
        turn,
        id,
        name,
        fixture.host,
        "/status",
      ),
    )
  })
  let assert Ok(resume) = process.receive(paused, 5000)
  // The launcher lost the reply and saw a stopped sandbox. The hub's
  // single-connection pool must still be usable while DNS is paused.
  assert fixture.finish(hub, id) == 204
  assert session_sandboxes.unconfirmed(hub.database, turn.id) == Ok(True)
  assert fixture.callback(
      hub,
      fixture.launcher,
      turn,
      id,
      name,
      fixture.host,
      "/status",
    ).0
    == 403
  process.send(resume, Nil)
  assert process.receive(done, 5000) == Ok(#(200, "204"))
  assert session_sandboxes.unconfirmed(hub.database, turn.id) == Ok(False)
}

pub fn only_an_open_command_can_dispatch_and_only_once_test() -> Nil {
  use hub, name, turn, _ <- fixture.personal
  let calls = process.new_subject()
  let client =
    Client(..hub.keyed_get, resolve: fn(host) {
      process.send(calls, host)
      hub.keyed_get.resolve(host)
    })
  let hub = Context(..hub, keyed_get: client)
  let call = fn(id) {
    fixture.callback(
      hub,
      fixture.launcher,
      turn,
      id,
      name,
      fixture.host,
      "/status",
    ).0
  }
  let completed = fixture.admit(hub, name, turn, "command")
  assert fixture.finish(hub, completed) == 204
  let state = fixture.admit(hub, name, turn, "state")
  let live = fixture.admit(hub, name, turn, "command")
  assert call(completed) == 403
  assert call(state) == 403
  assert call("00000000000000000000000000000000") == 403
  assert call("invalid") == 403
  assert process.receive(calls, 0) == Error(Nil)
  assert call(live) == 200
  assert call(string.lowercase(live)) == 403
  assert process.receive(calls, 0) == Ok(fixture.host)
  assert process.receive(calls, 0) == Error(Nil)
  assert fixture.finish(hub, state) == 204
  assert fixture.finish(hub, live) == 204
}

/// The same internal route and turn proof as for admission. Keep the bash
/// result through the engine's journal route, not just an in-memory trace.
pub fn only_status_reaches_the_journal_and_no_input_reaches_the_log_test() -> Nil {
  use hub, name, turn, secret <- fixture.personal
  let start = action_log_support.mark(hub.database)
  let call = fn(host, path) {
    let id = fixture.admit(hub, name, turn, "command")
    use <- exception.defer(fn() {
      assert fixture.finish(hub, id) == 204
    })
    fixture.callback(hub, fixture.launcher, turn, id, name, host, path)
  }
  let assert #(200, status) = call(fixture.host, "/status")
  assert status == "204"
  let bad_host = "private.example.com"
  let bad_path = "/private-" <> secret
  assert call(bad_host, "/status").0 == 403
  assert call(fixture.host, bad_path).0 == 403
  let actions = action_log_support.after(hub.database, start)
  let entries = action_log_support.named(actions, "sandbox.keyed_get")
  let entry = fn(outcome) {
    #("sandbox.keyed_get", audit.Engine, Some(people.local_user.id), outcome)
  }
  assert action_log_support.who(entries)
    == [entry(audit.Allowed), entry(audit.Denied), entry(audit.Denied)]
  assert list.map(entries, fn(one) { dict.get(one.action.facts, "host") })
    == [Ok(audit.Code(fixture.host)), Error(Nil), Error(Nil)]
  assert action_log_support.named(actions, "sandbox.keyed_wait") == []
  let ask =
    history.ToolCall("a", "bash", "{\"command\":\"kumonren-get ./health\"}")
  let events =
    [
      history.Said(history.User("check")),
      history.Said(history.ModelReply("", "", [ask])),
      history.CallStarted("a"),
      history.Said(history.ToolResult("a", status, None)),
    ]
    |> list.map(history.Recorded(0, _))
  let assert #(200, _) =
    support.call(hub, turn, turn.token, "events", "k", [
      #("events", history_wire.journal(events)),
    ])
  let assert #(200, journal) =
    support.call(hub, turn, turn.token, "history", "h", [])
  let assert Ok(recorded) = audit.events(hub.database, turn.id)
  assert string.contains(journal, "204")
  let saved = string.inspect(#(actions, recorded, journal))
  list.each([secret, bad_host, turn.token, fixture.launcher], fn(value) {
    assert !string.contains(saved, value)
  })
}

pub fn an_unavailable_key_keeps_the_checked_host_test() -> Nil {
  use hub, name, turn, _ <- fixture.personal
  let client = Client(..hub.keyed_get, read: fn(_) { Ok("") })
  let hub = Context(..hub, keyed_get: client)
  let start = action_log_support.mark(hub.database)
  let id = fixture.admit(hub, name, turn, "command")
  let reply =
    fixture.callback(
      hub,
      fixture.launcher,
      turn,
      id,
      name,
      fixture.host,
      "/status",
    )
  assert fixture.finish(hub, id) == 204
  assert reply.0 == 503
  let assert [entry] =
    action_log_support.after(hub.database, start)
    |> action_log_support.named("sandbox.keyed_get")
  assert entry.action.outcome == audit.Unconfirmed
  assert dict.get(entry.action.facts, "host") == Ok(audit.Code(fixture.host))
}

pub fn rights_and_host_lists_are_checked_again_after_admission_test() -> Nil {
  use hub, name, turn, _ <- fixture.personal
  let calls = process.new_subject()
  let client =
    Client(..hub.keyed_get, read: fn(file) {
      process.send(calls, file)
      hub.keyed_get.read(file)
    })
  let hub = Context(..hub, keyed_get: client)
  let call = fn(hub, turn, id, name) {
    fixture.callback(
      hub,
      fixture.launcher,
      turn,
      id,
      name,
      fixture.host,
      "/status",
    ).0
  }
  let admit = fn() { fixture.admit(hub, name, turn, "command") }
  let original = admit()
  assert call(hub, turn, original, "other") == 403
  let assert Ok(grant) =
    identity.verify_turn_token(hub.turn_key, hub.clock, turn.token, turn.id)
  let agent = support.fresh("a")
  agent_support.publish(
    hub.database,
    "company",
    agent,
    1,
    "tools: [sandbox]\nhosts: [other.example.com]\n",
    "Do it.",
  )
  let named =
    identity.Grant(
      ..grant,
      written_agent: Some("company/" <> agent <> ":1"),
      tools: ["sandbox"],
    )
  let assert Ok(token) =
    identity.issue_turn_token(hub.turn_key, hub.clock, named, 60)
  assert call(hub, support.Turn(..turn, token:), original, name) == 403
  assert fixture.finish(hub, original) == 204
  let company = admit()
  use <- exception.defer(fn() {
    assert egress.set(hub.database, egress.company, None) == Ok(Nil)
  })
  assert egress.set(hub.database, egress.company, Some([])) == Ok(Nil)
  assert call(hub, turn, company, name) == 403
  assert fixture.finish(hub, company) == 204
  assert egress.set(hub.database, egress.company, None) == Ok(Nil)
  let last = admit()
  let inactive = Context(..hub, is_active: fn(_) { Ok(False) })
  assert call(inactive, turn, last, name) != 200
  assert call(hub, turn, last, name) != 200
  assert fixture.finish(hub, last) == 204
  assert process.receive(calls, 0) == Error(Nil)
}
