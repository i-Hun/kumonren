import audit
import autonomy_store
import exception
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support
import hub/approval_api
import hub/autonomy
import hub/context.{type Context, Context}
import hub/keyed_get.{type Outgoing, Client}
import hub/keyed_get_support as fixture
import hub/support
import person_autonomy

const writes = ["POST", "PUT", "PATCH", "DELETE"]

type Keyed {
  Keyed(
    hub: Context,
    name: String,
    turn: support.Turn,
    sent: process.Subject(String),
  )
}

fn granted(run: fn(Keyed) -> Nil) -> Nil {
  use hub, name, turn, _ <- fixture.personal
  let assert Ok(grants) =
    fixture.grants("synthetic")
    |> string.replace(
      "[\"GET\"]",
      "[\"GET\",\"HEAD\",\"POST\",\"PUT\",\"PATCH\",\"DELETE\"]",
    )
    |> keyed_get.parse
  let sent = process.new_subject()
  let transport =
    Client(
      ..hub.keyed_get,
      grants:,
      read: fn(_) { Ok("synthetic-key") },
      send: fn(outgoing: Outgoing) {
        process.send(sent, outgoing.method)
        Ok(#(204, None))
      },
    )
  run(Keyed(Context(..hub, keyed_get: transport), name, turn, sent))
}

fn ask(keyed: Keyed, level: autonomy.Autonomy, method: String) -> Int {
  keyed_request(keyed, level, method).0
}

fn keyed_request(
  keyed: Keyed,
  level: autonomy.Autonomy,
  method: String,
) -> #(Int, String) {
  let hub = Context(..keyed.hub, autonomy: level)
  let id = fixture.admit(hub, keyed.name, keyed.turn, "command")
  use <- exception.defer(fn() {
    assert fixture.finish(hub, id) == 204
  })
  support.send(
    hub,
    support.post(
      "/internal/v1/sandbox-operations/keyed-get",
      fixture.launcher,
      "call",
      [
        #("operation_id", json.string(id)),
        #("turn_id", json.string(keyed.turn.id)),
        #("token", json.string(keyed.turn.token)),
        #("sandbox", json.string(keyed.name)),
        #("key", json.string("health")),
        #("host", json.string(fixture.host)),
        #("method", json.string(method)),
        #("path", json.string("/status")),
      ],
    ),
  )
}

fn not_sent(keyed: Keyed, level: autonomy.Autonomy) -> Nil {
  assert list.map(writes, ask(keyed, level, _)) == [403, 403, 403, 403]
  assert process.receive(keyed.sent, within: 0) == Error(Nil)
}

pub fn installation_ceiling_stops_every_granted_write_test() -> Nil {
  use keyed <- granted
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Yolo)
  not_sent(keyed, autonomy.Reversible)
  not_sent(keyed, autonomy.Read)
}

pub fn critical_requires_approval_for_delete_even_in_yolo_test() -> Nil {
  use keyed <- granted
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Yolo)

  let assert #(403, body) = keyed_request(keyed, autonomy.Critical, "DELETE")
  assert json.parse(body, decode.at(["error"], decode.string))
    == Ok("sandbox_approval_required")
  assert process.receive(keyed.sent, within: 0) == Error(Nil)

  assert ask(keyed, autonomy.Full, "DELETE") == 200
  assert process.receive(keyed.sent, within: 0) == Ok("DELETE")
}

pub fn critical_allows_other_granted_methods_in_yolo_test() -> Nil {
  use keyed <- granted
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Yolo)

  let methods = ["POST", "PUT", "PATCH", "GET", "HEAD"]
  let observed =
    list.map(methods, fn(method) {
      let status = ask(keyed, autonomy.Critical, method)
      #(status, process.receive(keyed.sent, within: 0))
    })
  assert observed == list.map(methods, fn(method) { #(200, Ok(method)) })
}

pub fn a_selected_limited_mode_stops_every_granted_write_test() -> Nil {
  use keyed <- granted
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Limited)
  not_sent(keyed, autonomy.Full)
}

pub fn inherited_limited_mode_stops_every_granted_write_test() -> Nil {
  use keyed <- granted
  let db = keyed.hub.database
  use <- exception.defer(fn() {
    assert autonomy_store.choose_mode(db, "local", person_autonomy.Full)
      == Ok(Nil)
  })
  let assert Ok(Nil) =
    autonomy_store.choose_mode(db, "local", person_autonomy.Limited)
  not_sent(keyed, autonomy.Full)
}

pub fn full_asks_about_a_deletion_alone_and_is_the_default_test() -> Nil {
  use keyed <- granted
  let only_delete = fn() {
    assert ask(keyed, autonomy.Full, "DELETE") == 403
    assert process.receive(keyed.sent, within: 0) == Error(Nil)
    list.each(["POST", "PUT", "PATCH"], fn(method) {
      assert ask(keyed, autonomy.Full, method) == 200
      assert process.receive(keyed.sent, within: 0) == Ok(method)
    })
  }
  only_delete()
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Full)
  only_delete()
  not_sent(keyed, autonomy.Reversible)
}

pub fn an_explicit_final_aspect_stops_every_granted_write_test() -> Nil {
  use keyed <- granted
  let db = keyed.hub.database
  let assert Ok(Nil) =
    autonomy_store.choose_mode(db, "local", person_autonomy.Yolo)
  use <- exception.defer(fn() {
    assert autonomy_store.reset_aspect(db, "local", person_autonomy.Final)
      == Ok(Nil)
    assert autonomy_store.choose_mode(db, "local", person_autonomy.Full)
      == Ok(Nil)
  })
  let assert Ok(Nil) =
    autonomy_store.set_aspect(
      db,
      "local",
      person_autonomy.Unlimited,
      person_autonomy.Final,
      person_autonomy.AskMe,
    )
  not_sent(keyed, autonomy.Full)
}

pub fn an_exact_bash_rule_can_override_final_but_not_the_ceiling_test() -> Nil {
  use keyed <- granted
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Yolo)
  let db = keyed.hub.database
  use <- exception.defer(fn() {
    assert autonomy_store.set_tool(db, "local", "bash", None) == Ok(Nil)
  })
  let assert Ok(Nil) =
    autonomy_store.set_tool(db, "local", "bash", Some(person_autonomy.AskMe))
  not_sent(keyed, autonomy.Full)
  list.each(["GET", "HEAD"], fn(method) {
    assert ask(keyed, autonomy.Read, method) == 200
    assert process.receive(keyed.sent, within: 0) == Ok(method)
  })
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Limited)
  let assert Ok(Nil) =
    autonomy_store.set_tool(
      db,
      "local",
      "bash",
      Some(person_autonomy.AgentDecides),
    )
  // The mode of this conversation asks more than the rule of the person.
  not_sent(keyed, autonomy.Full)
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Full)
  not_sent(keyed, autonomy.Reversible)
  list.each([autonomy.Full, autonomy.Critical], fn(level) {
    assert ask(keyed, level, "PUT") == 200
    assert process.receive(keyed.sent, within: 0) == Ok("PUT")
  })
  assert ask(keyed, autonomy.Critical, "DELETE") == 403
  assert process.receive(keyed.sent, within: 0) == Error(Nil)
}

pub fn yolo_dispatches_granted_writes_without_a_prompt_and_keeps_the_audit_test() -> Nil {
  use keyed <- granted
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Yolo)
  let start = action_log_support.mark(keyed.hub.database)
  list.each(writes, fn(method) {
    assert ask(keyed, autonomy.Full, method) == 200
    assert process.receive(keyed.sent, within: 0) == Ok(method)
  })
  assert approval_api.card(keyed.hub, keyed.turn.id) == Ok(None)
  let entries =
    action_log_support.after(keyed.hub.database, start)
    |> action_log_support.named("sandbox.keyed_get")
  assert action_log_support.who(entries)
    == list.map(writes, fn(_) {
      #("sandbox.keyed_get", audit.Engine, Some("local"), audit.Allowed)
    })
}

pub fn the_log_tells_a_read_from_a_change_and_from_a_removal_test() -> Nil {
  use keyed <- granted
  let effects = fn(level, methods) {
    let start = action_log_support.mark(keyed.hub.database)
    list.each(methods, ask(keyed, level, _))
    action_log_support.after(keyed.hub.database, start)
    |> action_log_support.named("sandbox.keyed_get")
    |> list.map(fn(entry) { dict.to_list(entry.action.facts) })
  }
  let effect = fn(word) { [#("effect", audit.Code(word))] }
  fixture.choose_mode(keyed.hub, keyed.turn, person_autonomy.Full)
  let all = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"]
  let told =
    ["read", "read", "change", "change", "change", "removal"]
    |> list.map(effect)
  assert effects(autonomy.Full, all) == told
  // A refused one too, but not a word that is no method.
  assert effects(autonomy.Read, writes) == list.drop(told, 2)
  assert effects(autonomy.Full, ["secret-word"]) == [[]]
}
