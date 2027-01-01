//// The launcher holds an operation independently of the engine's lease.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/action_log_support
import hub/agent_support
import hub/config
import hub/context.{type Context, Context}
import hub/launcher_setting
import hub/support.{type Turn}
import identity
import people
import session_sandboxes
import sessions
import storage
import wisp/simulate

const launcher = "launcher-0123456789abcdef0123456789abcdef"

fn personal(run: fn(Context, String) -> Nil) -> Nil {
  use database <- support.with_database
  let config =
    config.Config(
      ..support.configuration(),
      launcher: Some(launcher_setting.Launcher(
        "http://launcher",
        launcher,
        launcher_setting.nothing(),
      )),
    )
  // Turns that a test leaves behind must not come back while others run.
  let context =
    Context(..context.build(database, config, None), claim_seconds: 900)
  support.drain(context)
  let name = support.fresh("sandbox")
  run(support.in_sandbox(context, name), name)
}

fn operation() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}

fn post(
  context: Context,
  bearer: String,
  path: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  simulate.request(http.Post, "/internal/v1/sandbox-operations/" <> path)
  |> simulate.header("authorization", "Bearer " <> bearer)
  |> simulate.json_body(json.object(fields))
  |> support.send(context, _)
}

fn proof(
  turn: Turn,
  name: String,
  action: String,
  id: String,
) -> List(#(String, json.Json)) {
  [
    #("operation_id", json.string(id)),
    #("turn_id", json.string(turn.id)),
    #("token", json.string(turn.token)),
    #("sandbox", json.string(name)),
    #("action", json.string(action)),
  ]
}

fn finish(context: Context, bearer: String, id: String) -> #(Int, String) {
  post(context, bearer, "finish", [#("operation_id", json.string(id))])
}

pub fn a_completed_turn_keeps_the_sandbox_until_each_command_finishes_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let first = operation()
  let second = operation()
  let admit = fn(id) {
    post(context, launcher, "admit", proof(turn, name, "command", id))
  }
  assert admit(first) == #(204, "")
  assert admit(second) == #(204, "")
  assert admit(first).0 == 409
  let assert #(202, _) =
    support.message(context, support.fresh("other"), "waiting")
  assert sessions.complete_turn(context.turns, turn.id, 1, "done", "")
    == Ok(sessions.Completed)
  let claim = fn() { support.claim(context, support.fresh("next")) }
  assert claim() == #(204, "")
  assert finish(context, launcher, second) == #(204, "")
  assert finish(context, launcher, second).0 == 409
  assert claim() == #(204, "")
  assert finish(context, launcher, first) == #(204, "")
  let assert #(200, body) = claim()
  assert support.text_of(body, "question") == "waiting"
}

pub fn only_the_launcher_can_admit_and_finish_a_proven_personal_operation_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let id = operation()
  let request = proof(turn, name, "command", id)
  let key = identity.sandbox_key(launcher, name)
  let others = [key, turn.token, support.access_token, support.engine_token]
  list.each(others, fn(token) {
    assert post(context, token, "admit", request).0 == 401
  })
  assert post(context, launcher, "admit", proof(turn, "other", "command", id)).0
    == 409
  let wrong = support.Turn(..turn, id: support.fresh("other"))
  assert post(context, launcher, "admit", proof(wrong, name, "command", id)).0
    == 403
  let forged = support.Turn(..turn, token: key)
  assert post(context, launcher, "admit", proof(forged, name, "command", id)).0
    == 401
  let expired =
    Context(
      ..context,
      clock: identity.clock(fn() { context.clock.now() + 1000 }),
    )
  assert post(expired, launcher, "admit", request).0 == 401
  assert post(context, launcher, "admit", proof(turn, name, "command", "ab")).0
    == 409
  assert post(context, launcher, "admit", proof(turn, name, "remove", id)).0
    == 409
  assert post(context, launcher, "admit", request) == #(204, "")
  list.each(others, fn(token) {
    assert finish(context, token, id).0 == 401
  })
  assert finish(expired, launcher, id) == #(204, "")
  assert post(context, launcher, "admit", request).0 == 409
}

/// The launcher proved itself, so a stranger who was refused before does not
/// hide a bad turn token that it sends.
pub fn each_bad_turn_token_of_the_launcher_is_in_the_log_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let forged = support.Turn(..turn, token: "forged")
  let expired =
    Context(
      ..context,
      clock: identity.clock(fn() { context.clock.now() + 1000 }),
    )
  let start = action_log_support.mark(context.database)
  assert support.call(context, turn, forged.token, "renew", "k", []).0 == 401
  let request = proof(forged, name, "command", operation())
  assert post(context, launcher, "admit", request).0 == 401
  let request = proof(turn, name, "command", operation())
  assert post(expired, launcher, "admit", request).0 == 401
  let entries =
    action_log_support.after(context.database, start)
    |> action_log_support.targeting("engine/turn")
  assert action_log_support.who(entries)
    == list.repeat(#("token.refused", audit.Anonymous, None, audit.Denied), 3)
}

pub fn late_stop_carries_no_authority_across_personal_sessions_test() -> Nil {
  use context, name <- personal
  let session = support.fresh("old")
  let old = support.claimed(context, session)
  assert sessions.stop_turn(context.turns, session, old.id)
    == Ok(sessions.StopAsked)
  assert support.call(context, old, old.token, "renew", "renew", [])
    == #(409, "{\"error\":\"turn_stopped\"}")
  let stop = proof(old, name, "stop", operation())
  // A person who left can still have their running command stopped.
  let gone = Context(..context, is_active: fn(_) { Ok(False) })
  let halt = operation()
  assert post(gone, launcher, "admit", proof(old, name, "stop", halt))
    == #(204, "")
  assert finish(gone, launcher, halt) == #(204, "")
  let assert #(200, _) =
    support.call(context, old, old.token, "stopped", "stopped", [])
  let next = support.claimed(context, support.fresh("new"))
  assert post(context, launcher, "admit", stop).0 == 409
  let id = operation()
  assert post(context, launcher, "admit", proof(next, name, "start", id))
    == #(204, "")
  assert post(context, launcher, "admit", stop).0 == 409
  assert finish(context, launcher, id) == #(204, "")
}

pub fn a_signed_nonpersonal_grant_cannot_open_the_personal_sandbox_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  let assert Ok(token) =
    identity.issue_turn_token(
      context.turn_key,
      context.clock,
      identity.Grant(..grant, agent: "compare_reports"),
      60,
    )
  let comparison = support.Turn(..turn, token:)
  let request = proof(comparison, name, "state", operation())
  assert post(context, launcher, "admit", request).0 == 403
}

/// The key of the sandbox may be known from another turn of the person.
pub fn an_agent_opens_a_sandbox_only_when_it_names_one_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  let agent = support.fresh("a")
  agent_support.publish(
    context.database,
    "company",
    agent,
    1,
    "tools: [sandbox]\n",
    "Do it.",
  )
  let admit = fn(tools, version) {
    let written_agent = Some("company/" <> agent <> ":" <> version)
    let assert Ok(token) =
      identity.issue_turn_token(
        context.turn_key,
        context.clock,
        identity.Grant(..grant, tools:, written_agent:),
        60,
      )
    let written = support.Turn(..turn, token:)
    let id = operation()
    #(
      post(context, launcher, "admit", proof(written, name, "command", id)).0,
      id,
    )
  }
  assert admit(["send"], "1").0 == 403
  let #(status, id) = admit(["send", "sandbox"], "1")
  assert status == 204
  assert finish(context, launcher, id) == #(204, "")
  // A grant for a missing publication stops the turn, even with sandbox access.
  assert admit(["send", "sandbox"], "2").0 == 409
  assert admit(["send", "sandbox"], "1").0 == 409
}

pub fn a_misdirected_admission_never_finishes_an_operation_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let id = operation()
  let request = proof(turn, name, "command", id)
  let asserted = [#("claim_number", json.int(1)), ..request]
  assert post(context, launcher, "admit", asserted).0 == 422
  assert post(context, launcher, "admit", request) == #(204, "")
  assert post(context, launcher, "finish", request).0 == 422
  assert finish(context, launcher, id) == #(204, "")
}

pub fn an_operation_in_the_sandbox_of_another_person_is_refused_test() -> Nil {
  use context, name <- personal
  let other = support.fresh("other")
  let mine = support.claimed(context, support.fresh("session"))
  let theirs =
    support.claimed(
      support.in_sandbox(context, other),
      support.fresh("session"),
    )
  let admit = fn(turn, name) {
    post(context, launcher, "admit", proof(turn, name, "command", operation())).0
  }
  assert admit(mine, other) == 409
  assert admit(theirs, name) == 409
}

pub fn a_person_who_left_gets_no_operation_admitted_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let id = operation()
  let request = proof(turn, name, "command", id)
  let gone = Context(..context, is_active: fn(_) { Ok(False) })
  let silent =
    Context(..context, is_active: fn(_) { Error(people.TryAgain("no answer")) })
  assert post(gone, launcher, "admit", request).0 == 403
  let look = operation()
  assert post(gone, launcher, "admit", proof(turn, name, "state", look))
    == #(204, "")
  assert finish(gone, launcher, look) == #(204, "")
  assert post(silent, launcher, "admit", request)
    == #(503, "{\"error\":\"try_again\"}")
  // Neither attempt left a row, or the same id could not be admitted now.
  assert finish(context, launcher, id).0 == 409
  assert post(context, launcher, "admit", request) == #(204, "")
  assert finish(gone, launcher, id) == #(204, "")
}

const local = "local"

fn facts(entry: audit.RecordedAction, name: String) -> Option(audit.Fact) {
  dict.get(entry.action.facts, name) |> option.from_result
}

pub fn an_admission_is_recorded_once_with_codes_only_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let start = action_log_support.mark(context.database)
  let id = operation()
  let request = proof(turn, name, "command", id)
  assert post(context, launcher, "admit", request) == #(204, "")
  assert post(context, launcher, "admit", request).0 == 409
  assert finish(context, launcher, id) == #(204, "")
  assert finish(context, launcher, id).0 == 409
  assert post(context, launcher, "admit", request).0 == 409
  let entries = action_log_support.after(context.database, start)
  let admitted =
    action_log_support.named(
      action_log_support.targeting(entries, "turn/" <> turn.id),
      "sandbox.admit",
    )
  assert action_log_support.who(admitted)
    == [#("sandbox.admit", audit.Engine, Some(local), audit.Allowed)]
  let assert [entry] = admitted
  assert facts(entry, "operation") == Some(audit.Code("command"))
  assert facts(entry, "turn_id") == Some(audit.Code(turn.id))
  assert action_log_support.named(entries, "sandbox.finish")
    |> list.filter(fn(entry) { entry.action.target == "turn/" <> turn.id })
    == []
  assert !string.contains(string.inspect(entries), id)
}

pub fn a_refused_operation_is_recorded_with_its_reason_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let start = action_log_support.mark(context.database)
  let gone = Context(..context, is_active: fn(_) { Ok(False) })
  assert post(
      gone,
      launcher,
      "admit",
      proof(turn, name, "command", operation()),
    ).0
    == 403
  assert post(
      context,
      launcher,
      "admit",
      proof(turn, "other", "start", operation()),
    ).0
    == 409
  assert post(
      context,
      launcher,
      "admit",
      proof(turn, name, "rm-rf", operation()),
    ).0
    == 409
  let entries =
    action_log_support.named(
      action_log_support.targeting(
        action_log_support.after(context.database, start),
        "turn/" <> turn.id,
      ),
      "sandbox.admit",
    )
  assert list.map(entries, fn(entry) {
      #(entry.action.outcome, facts(entry, "reason"), facts(entry, "operation"))
    })
    == [
      #(
        audit.Denied,
        Some(audit.Code("sandbox_not_allowed")),
        Some(audit.Code("command")),
      ),
      #(
        audit.Denied,
        Some(audit.Code("operation_refused")),
        Some(audit.Code("start")),
      ),
      #(
        audit.Denied,
        Some(audit.Code("operation_refused")),
        Some(audit.Code("other")),
      ),
    ]
}

pub fn a_refused_finish_is_recorded_test() -> Nil {
  use context, _ <- personal
  let start = action_log_support.mark(context.database)
  assert finish(context, launcher, operation()).0 == 409
  assert list.any(
    action_log_support.named(
      action_log_support.after(context.database, start),
      "sandbox.finish",
    ),
    fn(entry) { entry.action.outcome == audit.Denied },
  )
}

pub fn an_admission_that_cannot_be_recorded_is_not_given_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let id = operation()
  let refused =
    session_sandboxes.admit(
      context.database,
      id,
      name,
      "command",
      turn.id,
      session_of(context, turn),
      1,
      fn(_, _) { Error(storage.Unavailable) },
    )
  assert refused == Error(storage.Unavailable)
  // Nothing was stored, so the same id can still be admitted.
  assert post(context, launcher, "admit", proof(turn, name, "command", id))
    == #(204, "")
  assert finish(context, launcher, id) == #(204, "")
}

fn session_of(context: Context, turn: Turn) -> String {
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  grant.session_id
}

pub fn the_launcher_withdraws_an_admission_that_it_did_not_hear_of_test() -> Nil {
  use context, name <- personal
  let turn = support.claimed(context, support.fresh("session"))
  let start = action_log_support.mark(context.database)
  let #(stored, late) = #(operation(), operation())
  let request = fn(id) { proof(turn, name, "command", id) }
  let withdraw = fn(context, bearer, id) {
    post(context, bearer, "withdraw", request(id))
  }
  // The token of the turn is over and its person has left.
  let later =
    Context(
      ..context,
      clock: identity.clock(fn() { context.clock.now() + 1_000_000 }),
      is_active: fn(_) { Ok(False) },
    )
  assert post(context, launcher, "admit", request(stored)) == #(204, "")
  let key = identity.sandbox_key(launcher, name)
  list.each([key, turn.token, support.engine_token], fn(token) {
    assert withdraw(context, token, stored).0 == 401
  })
  assert withdraw(later, launcher, stored) == #(204, "")
  assert withdraw(later, launcher, stored) == #(204, "")
  assert finish(context, launcher, stored).0 == 409

  assert withdraw(later, launcher, late) == #(204, "")
  assert post(context, launcher, "admit", request(late)).0 == 409

  let forged = proof(support.Turn(..turn, token: key), name, "command", late)
  assert post(context, launcher, "withdraw", forged).0 == 401
  let wrong = support.Turn(..turn, id: support.fresh("other"))
  assert post(
      context,
      launcher,
      "withdraw",
      proof(wrong, name, "command", late),
    ).0
    == 403
  assert post(context, launcher, "withdraw", proof(turn, name, "rm-rf", late)).0
    == 409
  assert post(context, launcher, "withdraw", [
      #("operation_id", json.string(late)),
    ]).0
    == 422

  let entries =
    action_log_support.named(
      action_log_support.targeting(
        action_log_support.after(context.database, start),
        "turn/" <> turn.id,
      ),
      "sandbox.withdraw",
    )
  assert action_log_support.who(entries)
    == [
      #("sandbox.withdraw", audit.Engine, Some(local), audit.Done),
      #("sandbox.withdraw", audit.Engine, Some(local), audit.Done),
      #("sandbox.withdraw", audit.Engine, Some(local), audit.Denied),
    ]
  assert !string.contains(string.inspect(entries), stored)
}
