import autonomy_store
import exception
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history
import hub/action_log_support
import hub/autonomy
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/key_support
import hub/send_support
import hub/support.{type Turn}
import hub/team_board_support as board
import people
import person_autonomy
import session_machines
import sessions
import storage
import wisp/simulate

const tool = "machine_command"

const arguments = "{\"command\":\"pwd\"}"

fn dispatch(context: Context, turn: Turn, args: String) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send-call", [
    #("call_id", json.string("call")),
    #("tool", json.string(tool)),
    #("arguments", json.string(args)),
  ])
}

fn post(
  context: Context,
  path: String,
  token: String,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  support.send(
    context,
    support.post("/api/v1/" <> path, token, "request", fields),
  )
}

fn selected(run: fn(Context, Turn, String, String) -> Nil) -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  support.drain(context)
  let name = support.fresh("chat")
  let assert #(201, registration) =
    post(context, "machines", support.access_token, [])
  let secret = support.text_of(registration, "credential")
  let id = support.text_of(registration, "id")
  let other = support.claimed(context, support.fresh("other"))
  assert dispatch(context, other, arguments)
    == #(403, "{\"error\":\"tool_denied\"}")
  turns.finish(context, other, "done")
  let assert #(202, _) = support.message(context, name, name)
  let select =
    simulate.request(http.Put, "/api/v1/sessions/" <> name <> "/machine")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object([#("id", json.string(id))]))
  let assert #(204, _) = support.send(context, select)
  let #(turn, claim) = turns.take(context, name)
  assert list.contains(turns.tools(claim), tool)
  run(context, turn, name, secret)
}

fn claim(context: Context, secret: String, left: Int) -> String {
  assert left > 0
  case post(context, "machine/claim", secret, []) {
    #(204, _) -> {
      process.sleep(10)
      claim(context, secret, left - 1)
    }
    #(200, body) -> body
    _ -> panic as "claim refused"
  }
}

fn mark(context: Context, turn: Turn) -> Nil {
  let call = history.ToolCall("call", tool, arguments)
  let assert Ok(_) =
    history.record_batch(
      context.database,
      turn.id,
      "dispatch",
      [
        history.Said(history.ModelReply("", "", [call])),
        history.CallStarted("call"),
      ],
      None,
    )
  Nil
}

pub fn only_the_exact_started_call_can_reach_the_selected_machine_test() -> Nil {
  use context, turn, _, secret <- selected
  let assert #(403, _) = dispatch(context, turn, arguments)
  let assert #(422, _) =
    dispatch(context, turn, "{\"command\":\"pwd\",\"machine\":\"elsewhere\"}")
  let assert #(422, _) =
    dispatch(context, turn, "{\"command\":\"pwd\",\"background\":true}")
  let assert #(422, _) =
    dispatch(context, turn, "{\"command\":\"id\",\"command\":\"pwd\"}")
  mark(context, turn)
  let assert #(403, _) = dispatch(context, turn, "{\"command\":\"id\"}")
  let answer = process.new_subject()
  process.spawn(fn() {
    process.send(answer, dispatch(context, turn, arguments))
  })
  let delivery = claim(context, secret, 200)
  assert support.text_of(delivery, "command") == "pwd"
  let assert #(204, _) = post(context, "machine/claim", secret, [])
  let result = [
    #("id", json.string(support.text_of(delivery, "id"))),
    #("result", json.string("exit 0: /work")),
  ]
  let assert #(204, _) = post(context, "machine/complete", secret, result)
  let assert Ok(response) = process.receive(answer, 2000)
  assert send_support.content(response) == "exit 0: /work"
  let assert #(200, body) = dispatch(context, turn, arguments)
  assert support.text_of(body, "state") == "unknown"
  let assert #(204, _) = post(context, "machine/claim", secret, [])
  Nil
}

/// Whether the terminal asks about the command, and how many entries say that
/// nobody was asked.
fn confirms(
  mode: Option(person_autonomy.Mode),
  ceiling: autonomy.Autonomy,
) -> #(Bool, Int) {
  let answers = process.new_subject()
  selected(fn(context, turn, session, secret) {
    let context = Context(..context, autonomy: ceiling)
    let value =
      option.map(mode, fn(mode) {
        person_autonomy.Conversation(person_autonomy.Chosen(mode), None)
      })
    let assert Ok(Nil) =
      autonomy_store.set_conversation(
        context.database,
        person: people.local_user.id,
        session_id: session,
        value:,
      )
    mark(context, turn)
    let start = action_log_support.mark(context.database)
    let response = process.new_subject()
    process.spawn(fn() {
      process.send(response, dispatch(context, turn, arguments))
    })
    let delivery = claim(context, secret, 200)
    assert support.text_of(delivery, "command") == "pwd"
    let asks = string.contains(delivery, "\"confirm\":true")
    let entries =
      action_log_support.after(context.database, start)
      |> action_log_support.named("agent.unasked")
    let assert #(204, _) =
      post(context, "machine/complete", secret, [
        #("id", json.string(support.text_of(delivery, "id"))),
        #("result", json.string("exit 0: /work")),
      ])
    let assert Ok(reply) = process.receive(response, 2000)
    assert send_support.content(reply) == "exit 0: /work"
    turns.finish(context, turn, "done")
    process.send(answers, #(asks, list.length(entries)))
  })
  let assert Ok(answer) = process.receive(answers, 0)
  answer
}

pub fn only_yolo_runs_a_command_without_the_terminal_test() -> Nil {
  let asks = #(True, 0)
  assert confirms(None, autonomy.Full) == asks
  assert confirms(Some(person_autonomy.Limited), autonomy.Full) == asks
  assert confirms(Some(person_autonomy.Full), autonomy.Full) == asks
  assert confirms(Some(person_autonomy.Yolo), autonomy.Full) == #(False, 1)
  assert confirms(Some(person_autonomy.Yolo), autonomy.Critical) == asks
  assert confirms(Some(person_autonomy.Yolo), autonomy.Reversible) == asks
  assert confirms(Some(person_autonomy.Yolo), autonomy.Read) == asks
}

pub fn critical_requires_terminal_confirmation_despite_standing_permission_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  use <- exception.defer(fn() {
    assert autonomy_store.reset_aspect(
        database,
        person:,
        aspect: person_autonomy.Machine,
      )
      == Ok(Nil)
  })
  let assert Ok(Nil) =
    autonomy_store.set_aspect(
      database,
      person:,
      level: person_autonomy.Unlimited,
      aspect: person_autonomy.Machine,
      value: person_autonomy.AgentDecides,
    )
  assert confirms(None, autonomy.Full) == #(False, 1)
  assert confirms(None, autonomy.Critical) == #(True, 0)
  assert confirms(None, autonomy.Full) == #(False, 1)
}

pub fn the_person_can_ask_about_commands_at_yolo_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  use <- exception.defer(fn() {
    assert autonomy_store.reset_aspect(
        database,
        person:,
        aspect: person_autonomy.Machine,
      )
      == Ok(Nil)
  })
  let assert Ok(Nil) =
    autonomy_store.set_aspect(
      database,
      person:,
      level: person_autonomy.Unlimited,
      aspect: person_autonomy.Machine,
      value: person_autonomy.AskMe,
    )
  assert confirms(Some(person_autonomy.Yolo), autonomy.Full) == #(True, 0)
}

pub fn a_delivery_that_ends_without_a_result_is_unknown_test() -> Nil {
  use context, turn, session, secret <- selected
  mark(context, turn)
  let answer = process.new_subject()
  process.spawn(fn() {
    process.send(answer, dispatch(context, turn, arguments))
  })
  let _ = claim(context, secret, 200)
  let assert Ok(Nil) =
    session_machines.select(context.database, people.local_user.id, session, "")
  let assert Ok(#(200, body)) = process.receive(answer, 2000)
  assert support.text_of(body, "state") == "unknown"
  let assert #(204, _) = post(context, "machine/claim", secret, [])
  Nil
}

pub fn no_grant_for_a_program_or_a_team_or_its_executors_test() -> Nil {
  use world <- board.with_world
  let context = world.context
  let key = key_support.key(context, people.local_user.id)
  let message = support.fresh("program")
  let assert #(202, _) = key_support.say(context, key, "orders", message)
  let #(program, claim) = turns.take(context, message)
  assert !list.contains(turns.tools(claim), tool)
  let assert #(403, _) = dispatch(context, program, arguments)
  turns.finish(context, program, "done")
  let lead = turns.lead(world)
  assert !list.contains(turns.tools(lead.claim), tool)
  let assert #(403, _) = dispatch(context, lead.turn, arguments)
  let parts = turns.two()
  assert turns.split(context, lead.turn, parts) == send_support.waiting
  list.each(parts, fn(part) {
    let #(turn, claim) = turns.take(context, part.title)
    assert !list.contains(turns.tools(claim), tool)
    let assert #(403, _) = dispatch(context, turn, arguments)
    turns.finish(context, turn, "done")
  })
  let _ = send_support.content(turns.split(context, lead.turn, parts))
  turns.finish(context, lead.turn, "done")
}

pub fn an_automated_correction_takes_the_machine_out_of_the_turn_test() -> Nil {
  use context, turn, name, secret <- selected
  mark(context, turn)
  let assert Ok(Nil) = {
    use tx <- storage.transaction(context.database, fn(failure) { failure })
    let #(automatic, _) = sessions.in_transaction(tx, True)
    let assert Ok(_) =
      sessions.accept_message(
        automatic,
        name,
        "job",
        "run",
        people.local_user.id,
      )
    Ok(Nil)
  }
  let assert #(403, _) = dispatch(context, turn, arguments)
  let assert #(204, _) = post(context, "machine/claim", secret, [])
  Nil
}
