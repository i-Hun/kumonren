//// A summary that a person asked for with a command helps the next answer. It
//// must not cost that answer, and the reply must not promise it for nothing.

import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/history_wire
import hub/support.{type Turn}
import model_routes
import models
import pog
import sessions

const long_answer_words = 200

fn hub(run: fn(Context, process.Subject(String)) -> Nil) -> Nil {
  // A call instead of a text: no summary can be read from it.
  let output =
    "{\"content\":\"\",\"tool_calls\":[{\"id\":\"c\",\"name\":\"shell\",\"arguments\":\"{}\"}]}"
  hub_with(fn() { answered(output, 100) }, run)
}

fn answered(
  output: String,
  tokens: Int,
) -> Result(models.Answer, models.Interrupted) {
  Ok(models.Answer(support.model, output, tokens, 10, 0, 0))
}

fn hub_with(
  reply: fn() -> Result(models.Answer, models.Interrupted),
  run: fn(Context, process.Subject(String)) -> Nil,
) -> Nil {
  use database <- support.with_database
  let sent = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sent, request.input)
      reply()
    })
  // A quota of its own: the wait of one test must not hold up another.
  let context =
    Context(
      ..support.hub(database, Some(provider)),
      quota: support.fresh("quota"),
    )
  support.drain(context)
  run(context, sent)
  // A long wait also cools the route of the shared test model, which other
  // tests use.
  let assert Ok(_) =
    pog.query("delete from models.cooldown where quota = 'route:' || $1")
    |> pog.parameter(pog.text(support.model))
    |> pog.execute(database)
  Nil
}

fn send(context: Context, id: String, text: String) -> Turn {
  let assert #(202, _) =
    support.send(
      context,
      support.post(
        "/api/v1/sessions/" <> id <> "/messages",
        support.access_token,
        support.fresh("message"),
        [#("text", json.string(text))],
      ),
    )
  let #(claim_key, body) = support.claim_until(context, text, 1000)
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  let assert #(200, _) =
    support.call(context, turn, turn.token, "events", support.fresh("row"), [
      #(
        "events",
        history_wire.messages([history.System("Rules"), history.User(text)]),
      ),
    ])
  turn
}

fn answer(context: Context, turn: Turn, text: String) -> Nil {
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(
      context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: json.to_string(json.object([#("text", json.string(text))])),
      private_draft: "",
    )
  Nil
}

fn command(context: Context, id: String, name: String) -> #(Int, String) {
  support.post(
    "/api/v1/sessions/" <> id <> "/" <> name,
    support.access_token,
    support.fresh(name),
    [],
  )
  |> support.send(context, _)
}

fn planned(context: Context, turn: Turn) -> #(String, Int) {
  let assert #(200, body) =
    support.call(context, turn, turn.token, "context", "prepare", [
      #("tools_bytes", json.int(100)),
    ])
  #(support.text_of(body, "state"), string.length(body))
}

fn long() -> String {
  string.repeat("word ", long_answer_words)
}

const dropped = #(409, "{\"error\":\"summary_dropped\"}")

fn pay(context: Context, turn: Turn, through: Int) -> #(Int, String) {
  let key = "summary--" <> int.to_string(through) <> "-100"
  support.call(context, turn, turn.token, "model-calls", key, [
    #("model", json.string(support.model)),
    #("tools_bytes", json.int(100)),
  ])
}

pub fn an_unusable_summary_costs_one_request_and_no_message_test() -> Nil {
  use context, sent <- hub
  let id = support.fresh("unusable")
  answer(context, send(context, id, support.fresh("first")), long())
  assert command(context, id, "compact").0 == 202

  let turn = send(context, id, support.fresh("second"))
  assert planned(context, turn).0 == "summarize"
  assert pay(context, turn, 1) == dropped
  // The reply was lost: the same request gets the same one, and pays nothing.
  assert pay(context, turn, 1) == dropped
  assert list.length(inputs(sent, [])) == 1
  // The same turn goes on with the whole conversation, and so do the later.
  assert planned(context, turn).0 == "ready"
  answer(context, turn, "short")
  let third = send(context, id, support.fresh("third"))
  assert planned(context, third).0 == "ready"
  answer(context, third, "short")
}

fn inputs(sent: process.Subject(String), found: List(String)) -> List(String) {
  case process.receive(sent, 0) {
    Ok(input) -> inputs(sent, [input, ..found])
    Error(Nil) -> found
  }
}

/// One long exchange, a request to shorten it, and the next message.
fn asked(context: Context, id: String) -> Turn {
  answer(context, send(context, id, support.fresh("first")), long())
  assert command(context, id, "compact").0 == 202
  send(context, id, support.fresh("second"))
}

fn goes_on(context: Context, id: String, turn: Turn) -> Nil {
  assert planned(context, turn).0 == "ready"
  answer(context, turn, "short")
  let next = send(context, id, support.fresh("next"))
  assert planned(context, next).0 == "ready"
  answer(context, next, "short")
}

/// The request itself fails for good: the provider refuses it, the connection
/// is lost, or the answer names no price. The person still gets the answer.
pub fn a_summary_that_fails_for_good_costs_no_message_test() -> Nil {
  let failed = fn(failure) { Error(models.Interrupted(failure)) }
  list.each(
    [
      failed(models.Refused(400, models.NotAsked)),
      failed(models.Lost("closed")),
      failed(models.ContextOverflow),
      answered("{\"content\":\"Short\",\"tool_calls\":[]}", 0),
    ],
    fn(reply) {
      use context, _ <- hub_with(fn() { reply })
      let id = support.fresh("refused")
      let turn = asked(context, id)
      assert planned(context, turn).0 == "summarize"
      assert pay(context, turn, 1) == dropped
      assert pay(context, turn, 1) == dropped
      goes_on(context, id, turn)
    },
  )
}

/// Nothing is reserved here, so only the hub's own record tells the repeat.
pub fn a_summary_over_the_limit_of_the_turn_costs_no_message_test() -> Nil {
  use context, sent <- hub
  let id = support.fresh("limit")
  let turn = asked(context, id)
  let poor = Context(..context, turn_limit_micro: 1)
  assert pay(poor, turn, 1) == dropped
  assert pay(poor, turn, 1) == dropped
  assert inputs(sent, []) == []
  goes_on(context, id, turn)
}

const cooling = #(409, "{\"error\":\"models_cooling\"}")

/// The provider asks to wait longer than a turn sits out.
fn limited() -> Result(models.Answer, models.Interrupted) {
  Error(models.Interrupted(models.Refused(429, models.AskedMs(900_000))))
}

/// A wait is no failure: the turn sleeps, and the summary is made after it.
pub fn a_summary_that_must_wait_keeps_the_request_test() -> Nil {
  let replies = process.new_subject()
  use context, sent <- hub_with(fn() {
    let assert Ok(reply) = process.receive(replies, 0)
    reply
  })
  let id = support.fresh("waits")
  let turn = asked(context, id)
  process.send(replies, limited())
  assert pay(context, turn, 1) == cooling
  let assert Ok(Some(_)) = model_routes.parked(context.database, turn.id)
  assert planned(context, turn).0 == "summarize"

  process.send(
    replies,
    answered("{\"content\":\"Short\",\"tool_calls\":[]}", 100),
  )
  assert pay(context, turn, 1) == #(200, "{\"summary\":\"Short\"}")
  assert list.length(inputs(sent, [])) == 2
  assert model_routes.parked(context.database, turn.id) == Ok(None)
  goes_on(context, id, turn)
}

/// After the wait the provider refuses the summary for good.
pub fn a_summary_that_fails_after_a_wait_costs_no_message_test() -> Nil {
  let replies = process.new_subject()
  use context, _ <- hub_with(fn() {
    let assert Ok(reply) = process.receive(replies, 0)
    reply
  })
  let id = support.fresh("waited")
  let turn = asked(context, id)
  process.send(replies, limited())
  assert pay(context, turn, 1) == cooling
  process.send(
    replies,
    Error(models.Interrupted(models.Refused(400, models.NotAsked))),
  )
  assert pay(context, turn, 1) == dropped
  assert pay(context, turn, 1) == dropped
  goes_on(context, id, turn)
}

/// The waits of a turn are counted. A summary that used them up is dropped, and
/// the answer may wait anew.
pub fn a_summary_that_waited_too_often_costs_no_message_test() -> Nil {
  use context, _ <- hub_with(limited)
  let id = support.fresh("tired")
  let turn = asked(context, id)
  assert pay(context, turn, 1) == cooling
  let assert Ok(_) =
    pog.query(
      "update models.park set resumes = 8, until_at = now() where turn_id = $1",
    )
    |> pog.parameter(pog.text(turn.id))
    |> pog.execute(context.database)
  assert pay(context, turn, 1) == dropped
  assert model_routes.parked(context.database, turn.id) == Ok(None)
  assert pay(context, turn, 1) == dropped
  assert model_routes.park(context.database, turn.id, 1000) == Ok(1)
  goes_on(context, id, turn)
}

/// Without the summary the conversation does not fit: nothing is dropped.
pub fn a_summary_that_the_context_needs_is_not_dropped_test() -> Nil {
  use context, _ <- hub_with(fn() {
    Error(models.Interrupted(models.Refused(400, models.NotAsked)))
  })
  let id = support.fresh("needed")
  answer(
    context,
    send(context, id, support.fresh("first")),
    string.repeat("word ", 460),
  )
  assert command(context, id, "compact").0 == 202
  let turn =
    send(context, id, support.fresh("second ") <> string.repeat("why ", 180))
  let small = Context(..context, input_tokens: 3000)
  assert planned(small, turn).0 == "summarize"
  assert pay(small, turn, 1) == #(409, "{\"error\":\"model_unavailable\"}")
  // The request is there too, once there is room again.
  assert planned(context, turn).0 == "summarize"
}

/// Stop is no failure of the summary: the next message still makes it.
pub fn a_stop_keeps_the_request_test() -> Nil {
  let stop = process.new_subject()
  use context, _ <- hub_with(fn() {
    let assert Ok(run) = process.receive(stop, 0)
    run()
    Error(models.Interrupted(models.Lost("cancelled")))
  })
  let id = support.fresh("stopped")
  let turn = asked(context, id)
  assert planned(context, turn).0 == "summarize"
  process.send(stop, fn() {
    let assert Ok(_) = sessions.stop_turn(context.turns, id, turn.id)
    Nil
  })
  assert pay(context, turn, 1) == #(502, "{\"error\":\"outcome_unknown\"}")
  let assert Ok(_) = sessions.confirm_stop(context.turns, turn.id, 1)
  let next = send(context, id, support.fresh("next"))
  assert planned(context, next).0 == "summarize"
  answer(context, next, "short")
}

/// The summary is paid for once. Undo hides it with the exchange that it ends
/// with, and the person did not ask for another one.
pub fn a_fulfilled_request_is_not_paid_again_after_undo_test() -> Nil {
  use context, sent <- hub_with(fn() {
    answered("{\"content\":\"Short\",\"tool_calls\":[]}", 100)
  })
  let id = support.fresh("fulfilled")
  answer(context, send(context, id, support.fresh("first")), long())
  answer(context, send(context, id, support.fresh("second")), long())
  assert command(context, id, "compact").0 == 202
  let third = send(context, id, support.fresh("third"))
  assert planned(context, third).0 == "summarize"
  assert pay(context, third, 2) == #(200, "{\"summary\":\"Short\"}")
  assert planned(context, third).0 == "ready"
  answer(context, third, "short")
  assert command(context, id, "undo").0 == 200
  assert command(context, id, "undo").0 == 200

  let fourth = send(context, id, support.fresh("fourth"))
  assert planned(context, fourth).0 == "ready"
  assert list.length(inputs(sent, [])) == 1
  answer(context, fourth, "short")
}
