//// HTTP against a real inbox and journal. A read is not a delivery receipt.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import history
import hub/context.{type Context, Context}
import hub/history_wire
import hub/support.{type Turn, Turn, call}
import sessions

fn correct(ctx: Context, session: String, key: String, text: String) {
  support.send(
    ctx,
    support.post(
      "/api/v1/sessions/" <> session <> "/messages",
      support.access_token,
      key,
      [#("text", json.string(text))],
    ),
  )
}

fn pending(ctx: Context, turn: Turn) {
  let assert #(200, body) =
    call(ctx, turn, turn.token, "steering", "steering", [])
  let item = {
    use sequence <- decode.field("sequence", decode.int)
    use text <- decode.field("text", decode.string)
    decode.success(#(sequence, text))
  }
  let assert Ok(messages) =
    json.parse(body, decode.at(["messages"], decode.list(item)))
  messages
}

fn correction(sequence, text) {
  json.object([
    #("kind", json.string("user")),
    #("sequence", json.int(sequence)),
    #("text", json.string(text)),
  ])
}

fn record(ctx: Context, turn: Turn, key, events) {
  call(ctx, turn, turn.token, "events", key, [
    #("events", json.preprocessed_array(events)),
  ])
}

fn journal(ctx: Context, turn: Turn) {
  let assert #(200, body) =
    call(ctx, turn, turn.token, "history", "history", [])
  let events = decode.list(history_wire.event_decoder())
  let assert Ok(entries) = json.parse(body, decode.at(["entries"], events))
  entries
}

pub fn killed_reader_expiry_foreign_token_and_reclaim_test() {
  let ctx = support.hub(support.database(), None)
  support.drain(ctx)
  let other = support.claimed(ctx, support.fresh("other"))
  let id = support.fresh("session")
  let short = Context(..ctx, claim_seconds: 1)
  let turn = support.claimed(short, id)
  assert correct(ctx, id, "edit", "use B").0 == 202
  let seen = process.new_subject()
  let reader =
    process.spawn_unlinked(fn() {
      process.send(seen, pending(short, turn))
      process.receive_forever(process.new_subject())
    })
  assert process.receive(seen, within: 2000) == Ok([#(2, "use B")])
  process.kill(reader)
  assert call(ctx, turn, other.token, "steering", "read", []).0 == 403
  assert pending(ctx, other) == []
  let batch = [correction(2, "use B")]
  assert record(ctx, other, "wrong", batch).0 == 409
  assert journal(ctx, other) == []
  process.sleep(1100)
  let lost = #(409, "{\"error\":\"claim_lost\"}")
  assert call(ctx, turn, turn.token, "steering", "read", []) == lost
  assert record(ctx, turn, "retry", batch) == lost
  let key = support.fresh("new")
  let assert #(200, body) = support.claim(ctx, key)
  let next =
    Turn(support.text_of(body, "turn_id"), support.text_of(body, "token"), key)
  assert next.id == turn.id
  assert call(ctx, turn, turn.token, "steering", "read", []) == lost
  assert record(ctx, turn, "retry", batch) == lost
  assert pending(ctx, next) == [#(2, "use B")]
  assert journal(ctx, next) == []
  assert record(ctx, next, "retry", batch).0 == 200
  assert record(ctx, next, "retry", batch).0 == 200
  assert record(ctx, next, "different", batch).0 == 409
  assert pending(ctx, next) == []
  assert journal(ctx, next) == [history.Said(history.User("use B"))]
}

pub fn reclaim_replays_a_paid_reply_before_changing_its_input_test() {
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let ctx = support.hub(support.database(), Some(provider))
  support.drain(ctx)
  let short = Context(..ctx, claim_seconds: 1)
  let id = support.fresh("session")
  let turn = support.claimed(short, id)
  let model = support.model_body(support.model)
  let assert #(200, paid) =
    call(short, turn, turn.token, "model-calls", "model-1", model)
  assert correct(ctx, id, "edit", "new input").0 == 202
  // The engine died after paying but before recording the reply. Changing
  // model-1's input now would conflict with the saved request digest.
  process.sleep(1100)
  let key = support.fresh("reclaim")
  let assert #(200, body) = support.claim(ctx, key)
  let next =
    Turn(support.text_of(body, "turn_id"), support.text_of(body, "token"), key)
  assert next.id == turn.id
  assert pending(ctx, next) == []
  assert call(ctx, next, next.token, "model-calls", "model-1", model)
    == #(200, paid)
  assert support.count(sends) == 1
  let reply = history.ModelReply(support.text_of(paid, "output"), "", [])
  assert call(ctx, next, next.token, "events", "reply", [
      #("events", history_wire.messages([reply])),
    ]).0
    == 200
  assert pending(ctx, next) == [#(2, "new input")]
  assert record(ctx, next, "edit", [correction(2, "new input")]).0 == 200
  assert journal(ctx, next)
    == [history.Said(reply), history.Said(history.User("new input"))]
}

pub fn only_the_matching_journal_batch_acknowledges_the_read_prefix_test() {
  let ctx = support.hub(support.database(), None)
  let id = support.fresh("session")
  let turn = support.claimed(ctx, id)
  let tool = history.ModelReply("", "", [history.ToolCall("a", "read", "{}")])
  assert call(ctx, turn, turn.token, "events", "work", [
      #("events", history_wire.messages([tool])),
    ]).0
    == 200
  assert correct(ctx, id, "a", "same").0 == 202
  assert pending(ctx, turn) == [#(2, "same")]
  assert correct(ctx, id, "b", "same").0 == 202
  let first = correction(2, "same")
  let second = correction(3, "same")
  assert record(ctx, turn, "open", [first])
    == #(409, "{\"error\":\"calls_open\"}")
  let skipped =
    json.object([
      #("kind", json.string("tool_result")),
      #("call_id", json.string("a")),
      #("content", json.string("skipped")),
    ])
  assert record(ctx, turn, "cut", [skipped, second]).0 == 409
  assert record(ctx, turn, "cut", [skipped, correction(2, "changed")]).0 == 409
  assert pending(ctx, turn) == [#(2, "same"), #(3, "same")]
  assert journal(ctx, turn) == [history.Said(tool)]
  assert record(ctx, turn, "cut", [skipped, first]).0 == 200
  assert record(ctx, turn, "cut", [skipped, second]).0 == 409
  assert record(ctx, turn, "cut", [skipped, first]).0 == 200
  assert pending(ctx, turn) == [#(3, "same")]
  let finish = [
    #("answer", json.string("{\"deltas\":[]}")),
    #("private_draft", json.string("")),
  ]
  assert call(ctx, turn, turn.token, "finish", "finish", finish)
    == #(409, "{\"error\":\"steering_pending\"}")
  assert record(ctx, turn, "last", [second]).0 == 200
  assert journal(ctx, turn)
    == [
      history.Said(tool),
      history.Said(history.ToolResult("a", "skipped")),
      history.Said(history.User("same")),
      history.Said(history.User("same")),
    ]
  assert call(ctx, turn, turn.token, "finish", "finish", finish).0 == 200
  assert correct(ctx, id, "a", "same").0 == 202
  let assert Ok([_, a, b]) = sessions.read_session(ctx.turns, id)
  assert a.correction_read == Some(True) && b.correction_read == Some(True)
}

pub fn stop_and_failure_pass_only_unread_corrections_to_the_next_turn_test() {
  let ctx = support.hub(support.database(), None)
  use stop <- list.each([True, False])
  let id = support.fresh("session")
  let turn = support.claimed(ctx, id)
  let question = "next " <> id
  assert correct(ctx, id, "a", "already read").0 == 202
  assert correct(ctx, id, "b", question).0 == 202
  assert record(ctx, turn, "read", [correction(2, "already read")]).0 == 200
  case stop {
    True -> {
      assert sessions.stop_turn(ctx.turns, id, turn.id)
        == Ok(sessions.StopAsked)
      assert call(ctx, turn, turn.token, "steering", "read", []).0 == 409
      let assert Ok([_, _, queued]) = sessions.read_session(ctx.turns, id)
      assert queued.correction_read == None && queued.turn == None
      assert sessions.confirm_stop(ctx.turns, turn.id, 1)
        == Ok(sessions.StopConfirmed)
      assert sessions.confirm_stop(ctx.turns, turn.id, 1)
        == Ok(sessions.StopConfirmedBefore)
    }
    False -> {
      assert sessions.fail_turn(ctx.turns, turn.id, 1, "failed")
        == Ok(sessions.TurnFailed)
      assert sessions.fail_turn(ctx.turns, turn.id, 1, "failed")
        == Ok(sessions.TurnFailedBefore)
    }
  }
  assert correct(ctx, id, "b", question).0 == 202
  let assert Ok([_, delivered, next]) = sessions.read_session(ctx.turns, id)
  assert delivered.correction_read == Some(True) && delivered.turn == None
  let assert Some(active) = next.turn
  let #(_, body) = support.claim_until(ctx, question, 1000)
  assert active.turn_id == support.text_of(body, "turn_id")
  let next_turn = Turn(active.turn_id, support.text_of(body, "token"), "")
  assert pending(ctx, next_turn) == []
  let assert Ok(previous) = sessions.prior_exchanges(ctx.db, active.turn_id)
  assert previous.exchanges == []
}
