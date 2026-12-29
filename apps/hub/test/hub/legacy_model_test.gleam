//// Pre-selection conversations have messages and turns but no model_name.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import history
import hub/budget_setting
import hub/context.{type Context}
import hub/model_choice_test
import hub/support
import sessions
import storage
import usage

fn older(context: Context, name: String) -> String {
  let assert Ok(sessions.Accepted(1)) =
    sessions.accept_message(
      sessions.postgres(context.database),
      name,
      "old",
      name,
      "local",
    )
  let turn = support.fresh("turn")
  let assert Ok(sessions.Opened(_)) =
    sessions.open_turn(context.turns, turn, name, 1)
  turn
}

fn reserve(context: Context, turn: String, key: String, model: String) -> Nil {
  let store = usage.postgres(context.database)
  let request_id = turn <> "/" <> key
  let assert Ok(usage.Done) =
    usage.reserve(
      store,
      request_id:,
      turn_id: turn,
      account: context.account,
      period: context.period,
      route: model,
      request_digest: "digest",
      price_version: "test-1",
      maximum_micro: 100,
      turn_limit_micro: 1000,
      turn_request_limit: 10,
      shares: [],
    )
  let assert Ok(usage.Done) = usage.release(store, request_id:)
  Nil
}

const unavailable = #(409, "{\"error\":\"model_unavailable\"}")

pub fn an_unknown_previous_choice_cannot_be_set_even_by_a_replay_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let name = support.fresh("legacy")
  let _ = older(context, name)
  let assert #(200, body) = support.read(context, name)
  assert string.contains(body, "\"model\":null")
  assert support.message(context, name, "later") == unavailable
  let replay =
    support.post(
      "/api/v1/sessions/" <> name <> "/messages",
      support.access_token,
      "old",
      [
        #("text", json.string(name)),
        #("model", json.string(support.model)),
      ],
    )
  assert support.send(context, replay) == unavailable
  assert context.accept_message(name, "internal", "again", "local")
    == Error(sessions.ModelUnavailable)
  assert sessions.session_model(database, name) == Ok(None)
  let assert Ok([only]) = sessions.read_session(context.turns, name)
  assert only.text == name
  support.drain(context)
}

pub fn a_pending_turn_without_evidence_fails_before_any_charge_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let context =
    support.hub(
      database,
      Some(support.provider(sends, support.model, fn() { Nil })),
    )
  support.drain(context)
  let name = support.fresh("pending")
  let turn = older(context, name)
  assert support.claim(context, support.fresh("claim")).0 == 204
  assert sessions.read_turn(database, turn)
    == Ok(sessions.Failed("model_unavailable"))
  assert sessions.session_model(database, name) == Ok(None)
  assert usage.turn_costs(database, [turn]) == Ok([])
  assert support.count(sends) == 0
}

pub fn a_removed_historical_route_is_kept_on_read_and_never_replaced_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = support.fresh("removed")
  let turn = older(context, name)
  reserve(context, turn, "model-1", "retired")
  let assert #(200, body) = support.read(context, name)
  assert json.parse(body, decode.at(["model"], decode.string)) == Ok("retired")
  assert sessions.session_model(database, name) == Ok(Some("retired"))
  assert support.message(context, name, "again") == unavailable
  assert support.claim(context, support.fresh("claim")).0 == 204
  assert sessions.read_turn(database, turn)
    == Ok(sessions.Failed("model_unavailable"))
}

pub fn claim_recovers_the_opening_even_without_a_reservation_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = support.fresh("opened")
  let turn = older(context, name)
  let opening =
    "v1:{\"kind\":\"opening\",\"model\":\"retired\",\"profile\":\"personal\",\"reports\":[],\"tools\":[{\"name\":\"read\",\"description\":\"read\",\"parameters\":\"{}\",\"exclusive\":false}],\"request_limit\":3,\"context_window\":1000,\"max_output_tokens\":100}"
  let assert Ok(history.Written) = {
    use transaction <- storage.transaction(database, fn(_) { history.TryAgain })
    history.record_batch(
      transaction,
      turn,
      "open",
      [history.Said(history.User(name))],
      Some(opening),
    )
  }
  assert support.claim(context, support.fresh("claim")).0 == 204
  assert sessions.session_model(database, name) == Ok(Some("retired"))
  assert sessions.read_turn(database, turn)
    == Ok(sessions.Failed("model_unavailable"))
}

pub fn conflicting_routes_leave_history_readable_and_unbound_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let name = support.fresh("conflict")
  let turn = older(context, name)
  reserve(context, turn, "model-1", "old")
  reserve(context, turn, "model-2", support.model)
  let assert #(200, body) = support.read(context, name)
  assert string.contains(body, "\"model\":null")
  assert support.message(context, name, "again") == unavailable
  assert support.claim(context, support.fresh("claim")).0 == 204
  assert sessions.session_model(database, name) == Ok(None)
}

pub fn sending_recovers_a_known_model_and_new_internal_messages_bind_at_once_test() -> Nil {
  use database <- support.with_database
  let config = model_choice_test.settings()
  let assert Ok(Nil) = budget_setting.write(database, config)
  let context = context.build(database, config, None)
  support.drain(context)
  let name = support.fresh("known")
  let turn = older(context, name)
  reserve(context, turn, "model-1", "studio")
  assert support.message(context, name, "again").0 == 202
  assert sessions.session_model(database, name) == Ok(Some("studio"))
  let #(_, claim) = support.claim_until(context, name, 10)
  assert support.text_of(claim, "model") == "studio"
  assert support.text_of(claim, "model_profile") == "guided"
  let assert Ok(_) = sessions.fail_turn(context.turns, turn, 1, "drained")
  let internal = support.fresh("automated")
  assert context.accept_message(internal, "internal", "work", "local")
    == Ok(sessions.Accepted(1))
  assert sessions.session_model(database, internal) == Ok(Some(support.model))
  support.drain(context)
}
