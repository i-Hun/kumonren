//// Continue completed work through the real Hub, including across a new pool.

import agent_fence
import delegation
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/agent_support
import hub/config.{Config}
import hub/context.{type Context}
import hub/delegation_support as split
import hub/model_choice_test
import hub/model_setting
import hub/send_support
import hub/support.{type Turn}
import hub/team_board_support.{type World, World} as board
import sessions
import task_models
import usage

fn rebuilt(world: World, sent: process.Subject(String)) -> Context {
  let settings = model_choice_test.settings()
  let provider = fn(name) { support.provider(sent, name, fn() { Nil }) }
  let assert [studio] = settings.additional_models
  let studio =
    model_setting.Model(
      ..studio,
      provider: provider("studio"),
      turn_request_limit: 10,
    )
  context.build(
    world.database,
    Config(
      ..settings,
      claim_seconds: 900,
      turn_request_limit: 4,
      additional_models: [studio],
    ),
    Some(provider(support.model)),
  )
  |> support.with_sandboxes
}

fn start(
  context: Context,
  lead: Turn,
  call: String,
  work: delegation.Work,
) -> #(String, Turn, String) {
  let args =
    split.arguments([work], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let handle = delegation.task_id(lead.id, call, 0)
  assert string.contains(
    send_support.content(split.named(context, lead, call, args)),
    handle,
  )
  let #(worker, claim) = split.take(context, work.title)
  #(handle, worker, claim)
}

fn nested(
  world: World,
  written: String,
) -> #(Turn, Turn, String, Turn, String, String) {
  let root = split.lead(world).turn
  let #(_, parent, _) =
    start(
      world.context,
      root,
      "parent",
      split.part(support.fresh("Parent"), ""),
    )
  let assert Ok(_) =
    task_models.configure(
      world.database,
      "team/" <> world.team,
      Some("studio"),
      "helpers",
    )
  let title = support.fresh("Helper")
  let #(handle, first, claim) =
    start(world.context, parent, "nested", split.part(title, written))
  #(root, parent, handle, first, title, support.text_of(claim, "model"))
}

fn command(
  context: Context,
  lead: Turn,
  handle: String,
  prior: Turn,
  key: String,
  text: String,
) -> #(Int, String) {
  let args =
    json.object([
      #("handle", json.string(handle)),
      #("attempt", json.string(prior.id)),
      #("action", json.string("resume")),
      #("text", json.string(text)),
    ])
    |> json.to_string
  support.call(context, lead, lead.token, "send", key, [
    #("call_id", json.string(key)),
    #("tool", json.string("control_executor")),
    #("arguments", json.string(args)),
  ])
}

fn ask(
  context: Context,
  turn: Turn,
  name: String,
  key: String,
) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    key,
    support.model_body(name),
  )
}

pub fn a_completed_helper_resumes_once_on_its_saved_route_and_spends_the_root_budget_test() -> Nil {
  use world <- split.with_board
  let sent = process.new_subject()
  let context = rebuilt(world, sent)
  let world = World(..world, context:)
  use <- split.with_depth(context, 2)
  let #(root, parent, handle, first, title, model) = nested(world, "")
  assert model == "studio"
  assert ask(context, first, model, "initial").0 == 200
  let answer =
    json.object([
      #("text", json.string("The completed answer contains cedar-42.")),
    ])
  let assert #(200, _) =
    support.call(context, first, first.token, "finish", "finish", [
      #("answer", json.string(json.to_string(answer))),
      #("private_draft", json.string("notes-to-keep-private-387")),
    ])
  let assert Ok(Some(session)) =
    delegation.executor(world.database, handle, parent.id)
  let assert Ok(_) =
    task_models.configure(
      world.database,
      "team/" <> world.team,
      Some(support.model),
      "new-default",
    )

  use db <- support.with_database
  let fresh = rebuilt(World(..world, database: db), sent)
  let receipt =
    command(fresh, parent, handle, first, "resume", "Check the result")
  assert receipt.0 == 200 as receipt.1
  let text = send_support.content(receipt)
  assert string.contains(text, "\"state\":\"resumed\"") as text
  assert command(fresh, parent, handle, first, "resume", "Check the result")
    == receipt
  let #(next, claim) = split.take(fresh, title)
  assert next.id != first.id
  assert next.id == support.text_of(text, "attempt")
  assert support.text_of(claim, "model") == model
  let question = support.text_of(claim, "question")
  assert string.contains(question, "Check the result")
  assert string.contains(question, "cedar-42")
  assert !string.contains(question, "notes-to-keep-private-387")
  let assert Ok(entries) =
    sessions.read_session(fresh.turns, session_id: session)
  assert list.filter_map(entries, fn(entry) {
      option.to_result(entry.turn, Nil)
    })
    |> list.map(fn(turn) { turn.turn_id })
    == [first.id, next.id]
  assert ask(fresh, next, model, "continued").0 == 200
  assert ask(fresh, next, model, "last").0 == 200
  assert ask(fresh, next, model, "too-many")
    == #(409, "{\"error\":\"turn_request_limit_reached\"}")
  split.finish(fresh, next, "Checked.")
  let assert Ok(#(_, 3)) = usage.turn_used(db, root.id, "")
  assert usage.turn_used(db, parent.id, "") == Ok(#(0, 0))
  assert usage.turn_used(db, next.id, "") == Ok(#(0, 0))
  assert support.count(sent) == 3

  use db <- support.with_database
  let fresh = rebuilt(World(..world, database: db), sent)
  assert command(fresh, parent, handle, first, "resume", "Check the result")
    == receipt
  let exhausted =
    command(fresh, parent, handle, next, "exhausted", "")
    |> send_support.content
  assert string.contains(exhausted, "shared budget exhausted") as exhausted
  assert !split.claimable(fresh, title)
  assert board.status(world, handle) == "done"
}

pub fn a_completed_helpers_first_claim_keeps_its_original_instructions_test() -> Nil {
  use world <- split.with_board
  let sent = process.new_subject()
  let context = rebuilt(world, sent)
  let world = World(..world, context:)
  use <- split.with_depth(context, 2)
  let name = support.fresh("continuing")
  let scope = "team/" <> world.team
  let tools = "tools: [sandbox]\n"
  let original = "Finish the original assignment."
  agent_support.publish(world.database, scope, name, 1, tools, original)
  let #(_, parent, handle, first, title, _) =
    nested(world, scope <> "/" <> name)
  split.finish(context, first, "Completed the original assignment.")
  agent_support.publish(world.database, scope, name, 2, tools, "Revision two.")

  use db <- support.with_database
  let fresh = rebuilt(World(..world, database: db), sent)
  let receipt = command(fresh, parent, handle, first, "resume", "Verify it")
  let text = send_support.content(receipt)
  assert string.contains(text, "\"state\":\"resumed\"") as text
  agent_support.publish(
    world.database,
    scope,
    name,
    3,
    tools,
    "Revision three.",
  )

  use db <- support.with_database
  let fresh = rebuilt(World(..world, database: db), sent)
  let #(next, claim) = split.take(fresh, title)
  assert next.id == support.text_of(text, "attempt")
  assert json.parse(claim, decode.at(["agent", "instructions"], decode.string))
    == Ok(original)
  split.finish(fresh, next, "Verified the original result.")
}

pub fn a_narrower_publication_refuses_to_resume_the_original_helper_test() -> Nil {
  use world <- split.with_board
  let sent = process.new_subject()
  let context = rebuilt(world, sent)
  let world = World(..world, context:)
  use <- split.with_depth(context, 2)
  let name = support.fresh("narrowed")
  let scope = "team/" <> world.team
  agent_support.publish(
    world.database,
    scope,
    name,
    1,
    "tools: [sandbox, send]\n",
    "Help.",
  )
  let #(_, parent, handle, first, title, _) =
    nested(world, scope <> "/" <> name)
  split.finish(context, first, "Completed with the original powers.")
  agent_support.publish(
    world.database,
    scope,
    name,
    2,
    "tools: [sandbox]\n",
    "Help without sending.",
  )

  use db <- support.with_database
  let fresh = rebuilt(World(..world, database: db), sent)
  assert command(fresh, parent, handle, first, "narrowed", "")
    == #(403, "{\"error\":\"tool_denied\"}")
  assert !split.claimable(fresh, title)
  assert board.status(world, handle) == "done"
}

pub fn retirement_after_completion_refuses_a_new_attempt_test() -> Nil {
  use world <- split.with_board
  let sent = process.new_subject()
  let context = rebuilt(world, sent)
  let world = World(..world, context:)
  use <- split.with_depth(context, 2)
  let name = support.fresh("retiring")
  let scope = "team/" <> world.team
  agent_support.publish(world.database, scope, name, 1, "", "Help.")
  let #(_, parent, handle, first, title, _) =
    nested(world, scope <> "/" <> name)
  split.finish(context, first, "Completed before retirement.")
  assert board.status(world, handle) == "done"
  let assert Ok(_) =
    agent_fence.record_retirement(
      world.database,
      scope,
      name,
      1,
      retired: True,
      actor: world.admin,
    )
  use db <- support.with_database
  let fresh = rebuilt(World(..world, database: db), sent)
  let receipt = command(fresh, parent, handle, first, "retired", "")
  assert string.contains(send_support.content(receipt), "retired")
  assert !split.claimable(fresh, title)
  assert board.status(world, handle) == "done"
}
