import approvals
import audit
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history.{ModelReply, Said, ToolCall, ToolResult}
import hub/context.{type Context, Context}
import hub/erase
import hub/question_support
import hub/send_record
import hub/send_support
import hub/sql
import hub/support.{type Turn}
import memory
import people
import pog
import sessions
import storage

fn remember(context: Context, turn: Turn, text: String) -> #(Int, String) {
  let arguments = json.object([#("text", json.string(text))]) |> json.to_string
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string("remember")),
    #("tool", json.string("remember")),
    #("arguments", json.string(arguments)),
  ])
}

fn await_insert(
  tx: pog.Connection,
  done: process.Subject(#(Int, String)),
  attempts: Int,
) -> Nil {
  let assert True = attempts > 0
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> Nil
    [] -> {
      let assert Error(Nil) = process.receive(done, within: 10)
      await_insert(tx, done, attempts - 1)
    }
  }
}

pub fn an_unasked_remember_cannot_restore_a_fact_after_erasure_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  support.drain(context)
  let session = support.fresh("remember-erasure")
  let turn = support.claimed(context, session)
  question_support.person_is_asked(context, turn)
  let text = support.fresh("remembered-fact")
  // Resolving whose board supplies consent happens after the early claim
  // checks, before a clean conversation can write without a question.
  let board_store = fn(actor) {
    let assert Ok(sessions.StopAsked) =
      sessions.stop_turn(context.turns, session_id: session, turn_id: turn.id)
    let assert Ok(sessions.StopConfirmed) =
      sessions.confirm_stop(context.turns, turn_id: turn.id, claim_number: 1)
    let assert Ok(Nil) =
      erase.conversation(database, context.turns, session, by: audit.Engine)
    // The person can start a clean conversation under the same name, but
    // the vanished turn must not use it to pass the outside-history read.
    let assert #(202, _) = support.message(context, session, "Start again")
    context.board_store(actor)
  }
  let response = remember(Context(..context, board_store:), turn, text)
  let assert Ok(records) =
    memory.records(memory.postgres(database), person: people.local_user.id)
  assert !list.any(records, fn(record) { record.text == text })
  assert response == #(404, "{\"error\":\"unknown_turn\"}")
}

pub fn an_approved_remember_does_not_spend_its_yes_before_the_fact_test() -> Nil {
  use database <- support.with_database
  use blocker <- support.with_database
  let context = Context(..support.hub(database, None), approval_seconds: 600)
  support.drain(context)
  let session = support.fresh("remember-approval")
  let turn = support.claimed(context, session)
  question_support.person_is_asked(context, turn)
  let assert Ok(_) =
    history.record_event(
      context.history,
      turn_id: turn.id,
      request_key: "outside-call",
      event: Said(ModelReply("", "", [ToolCall("outside", "bash", "{}")])),
    )
  let assert Ok(_) =
    history.record_event(
      context.history,
      turn_id: turn.id,
      request_key: "outside-result",
      event: Said(ToolResult("outside", "external data", None)),
    )
  let text = support.fresh("remembered-fact")
  assert remember(context, turn, text) == send_support.waiting
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, "approve")
  let turn = send_support.resume(context, session)

  // An uncommitted row for the same request key stalls the INSERT, not the
  // early claim or approval checks. Roll the fixture row back to let it run.
  let record_id =
    send_record.request_id(turn.id, "remember")
    |> bit_array.from_string
    |> crypto.hash(crypto.Sha256, _)
    |> bit_array.base16_encode
    |> string.lowercase
  let record_id = "mem-" <> record_id
  let done = process.new_subject()
  let assert Error(Nil) = {
    use tx <- storage.transaction(blocker, fn(failure) {
      panic as string.inspect(failure)
    })
    let assert Ok(memory.Applied) =
      memory.add(
        memory.postgres(tx),
        person: people.local_user.id,
        record_id:,
        text: "A row only to make the insert wait",
      )
    process.spawn(fn() { process.send(done, remember(context, turn, text)) })
    await_insert(tx, done, 200)
    let assert Ok(Some(question)) = approvals.find_question(tx, card.id)
    assert question.state == approvals.Approved
    assert approvals.find_send(tx, turn.id, "remember") == Ok(None)
    Error(Nil)
  }

  let assert Ok(response) = process.receive(done, within: 3000)
  assert send_support.content(response) == "remembered, id: " <> record_id
  assert remember(context, turn, text) == response
  let assert Ok(Some(question)) = approvals.find_question(database, card.id)
  assert question.state == approvals.Used
  let assert Ok(records) =
    memory.records(memory.postgres(database), person: people.local_user.id)
  assert list.map(
      list.filter(records, fn(record) { record.record_id == record_id }),
      fn(record) { record.text },
    )
    == [text]
}
