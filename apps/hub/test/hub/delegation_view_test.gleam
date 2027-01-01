import delegation
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/answer_note
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/history_wire
import hub/openapi
import hub/split_task_test
import hub/steering_postgres_test as inbox
import hub/support.{type Turn}
import hub/team_board_api
import hub/team_board_support.{type World} as board
import pog
import sessions
import wisp/simulate

type Run {
  Run(
    conversation: String,
    state: String,
    live: option.Option(String),
    followup: option.Option(String),
    progress: option.Option(String),
    result: option.Option(String),
    input: option.Option(Int),
    output: option.Option(Int),
    cost: option.Option(Int),
  )
}

fn run_decoder() -> decode.Decoder(Run) {
  use conversation <- decode.field("conversation", decode.string)
  use state <- decode.field("state", decode.string)
  use live <- decode.field("live_turn_id", decode.optional(decode.string))
  use followup <- decode.field("followup", decode.optional(decode.string))
  use progress <- decode.field("progress", decode.optional(decode.string))
  use result <- decode.field("result", decode.optional(decode.string))
  use input <- decode.field("input_tokens", decode.optional(decode.int))
  use output <- decode.field("output_tokens", decode.optional(decode.int))
  use cost <- decode.field("cost_micro", decode.optional(decode.int))
  decode.success(Run(
    conversation:,
    state:,
    live:,
    followup:,
    progress:,
    result:,
    input:,
    output:,
    cost:,
  ))
}

fn parts(world: World, task: String) -> List(option.Option(Run)) {
  let body = board.read(world, task)
  let part = {
    use run <- decode.field("run", decode.optional(run_decoder()))
    decode.success(run)
  }
  let assert Ok(found) =
    json.parse(body, decode.at(["delegation", "parts"], decode.list(part)))
  found
}

fn lead_run(world: World, task: String) -> Run {
  let assert Ok(found) =
    json.parse(
      board.read(world, task),
      decode.at(["delegation", "lead", "run"], run_decoder()),
    )
  found
}

fn pays(context: Context, turn: Turn, key: String) -> Nil {
  let body = support.model_body(support.model)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "model-calls", key, body)
  Nil
}

fn stop(world: World, conversation: String, turn: String) -> Int {
  let url =
    "/api/v1/teams/"
    <> world.team
    <> "/sessions/"
    <> conversation
    <> "/turns/"
    <> turn
    <> "/stop"
  board.post(world, url, support.fresh("k"), []).0
}

fn reply(context: Context, worker: Turn, part: delegation.Work) -> Nil {
  let assert #(200, _) =
    support.call(context, worker, worker.token, "events", "events", [
      #(
        "events",
        history_wire.journal([
          history.Recorded(1, history.Said(history.User(part.instructions))),
          history.Recorded(
            2,
            history.Said(history.ModelReply("Halfway", "secret reasoning", [])),
          ),
        ]),
      ),
    ])
  Nil
}

pub fn the_lead_card_is_available_before_the_executor_card_exists_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world)
  let part = split.part(support.fresh("Not opened yet"), "")
  split_task_test.stored_only(world, lead, [part], 3600)
  assert split.tasks_named(world, part.title) == 0

  let body = board.read(world, lead.task)
  let decoder = {
    use title <- decode.field("title", decode.string)
    use status <- decode.field("status", decode.optional(decode.string))
    decode.success(#(title, status))
  }
  assert json.parse(
      body,
      decode.at(["delegation", "parts"], decode.list(decoder)),
    )
    == Ok([#(part.title, None)])
}

pub fn a_lead_and_its_executors_show_partial_and_final_results_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let lead = split.lead(world)
  let assert [first, second] as work = split.two()
  split.splits(context, lead.turn, work)
  let assert [Some(a), Some(b)] = parts(world, lead.task)
  assert a.input == None && b.input == None
  let #(worker, _) = split.take(context, first.title)
  let #(other, _) = split.take(context, second.title)
  reply(context, worker, first)
  split.finish(context, other, "Second answer")
  let body = board.read(world, lead.task)
  assert !string.contains(body, "secret reasoning")
  assert string.contains(body, "\"waits_on\":\"executors\"")
  let assert [Some(a), Some(b)] = parts(world, lead.task)
  assert a.state == "running" && a.progress == Some("Halfway")
  assert a.live == Some(worker.id)
  assert b.state == "done" && b.result == Some("Second answer")
  assert b.live == None
  let document = openapi.document()
  let schema = openapi.at(document, ["components", "schemas", "Delegation"])
  let shown = openapi.at(openapi.parse(body), ["delegation"])
  assert openapi.errors(document, schema, shown) == []
  // The screen of a part shows the same tree.
  let handle = delegation.task_id(lead.turn.id, "split", 0)
  assert list.length(parts(world, handle)) == 2
}

/// The lead's turn pays for its executors, but each node shows what it asked.
pub fn every_node_shows_the_usage_of_its_own_requests_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world)
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  let context = Context(..world.context, provider: Some(provider))
  pays(context, lead.turn, "model-1")
  let assert [first, second] as work = split.two()
  split.splits(context, lead.turn, work)
  let #(worker, _) = split.take(context, first.title)
  let #(other, _) = split.take(context, second.title)
  let alone = lead_run(world, lead.task)
  let assert Run(input: Some(input), output: Some(output), cost: Some(cost), ..) =
    alone
  pays(context, worker, "model-1")
  pays(context, worker, "model-2")
  let assert [Some(a), Some(b)] = parts(world, lead.task)
  assert a.input == Some(input * 2)
  assert a.output == Some(output * 2)
  assert a.cost == Some(cost * 2)
  assert b.input == None && b.output == None && b.cost == None
  let after = lead_run(world, lead.task)
  assert after.input == Some(input)
  assert after.output == Some(output)
  assert after.cost == Some(cost)
  split.finish(context, other, "Done")
}

/// The first turn pays for helpers of every level.
pub fn a_helper_of_a_helper_shows_its_own_usage_test() -> Nil {
  use world <- split.with_board
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  let context = Context(..world.context, provider: Some(provider))
  use <- split.with_depth(context, 2)
  let root = split.lead(world).turn
  let middle = split.part(support.fresh("Middle"), "")
  let _ = split.background(context, root, "call", middle)
  let #(parent, _) = split.take(context, middle.title)
  let leaf = split.part(support.fresh("Leaf"), "")
  let #(card, _) = split.background(context, parent, "call", leaf)
  let #(worker, _) = split.take(context, leaf.title)
  pays(context, parent, "model-1")
  pays(context, worker, "model-1")
  pays(context, worker, "model-2")
  let assert Some(cost) = lead_run(world, card).cost
  let assert [Some(run)] = parts(world, card)
  assert run.cost == Some(cost * 2)
  assert run.input != None && run.output != None
}

/// A spare model adds its line around the answer; an erased turn leaves the
/// row of its attempt behind.
pub fn a_noted_answer_is_unwrapped_and_an_erased_turn_is_not_an_error_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let lead = split.lead(world)
  let part = split.part(support.fresh("Noted"), "")
  split.splits(context, lead.turn, [part])
  let #(worker, _) = split.take(context, part.title)
  split.finish(context, worker, "Plain words")
  let noted =
    answer_note.store("{\"text\":\"Plain words\"}", ["Spare line."], [])
  let assert Ok(_) =
    pog.query("update sessions.answer set body = $2 where turn_id = $1")
    |> pog.parameter(pog.text(worker.id))
    |> pog.parameter(pog.text(noted))
    |> pog.execute(world.database)
  let assert [Some(done)] = parts(world, lead.task)
  assert done.result == Some("Spare line.\n\nPlain words")
  let assert Ok(_) =
    pog.query(
      "insert into delegation.attempt (task_id, previous_id, turn_id)
       values ($1, $2, $3)",
    )
    |> pog.parameter(pog.text(delegation.task_id(lead.turn.id, "split", 0)))
    |> pog.parameter(pog.text(worker.id))
    |> pog.parameter(pog.text(support.fresh("erased")))
    |> pog.execute(world.database)
  let assert [Some(erased)] = parts(world, lead.task)
  assert erased.state == "not_started"
}

pub fn the_person_steers_a_running_executor_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let lead = split.lead(world)
  let part = split.part(support.fresh("Guided"), "")
  split.splits(context, lead.turn, [part])
  let #(worker, _) = split.take(context, part.title)
  let assert [Some(running)] = parts(world, lead.task)
  board.say(world, running.conversation, "Check the appendix")
  let assert [#(_, text)] = inbox.pending(context, worker)
  assert string.contains(text, "Check the appendix")
}

pub fn the_person_stops_and_continues_an_executor_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let lead = split.lead(world)
  let part = split.part(support.fresh("Research"), "")
  split.splits(context, lead.turn, [part])
  let #(worker, _) = split.take(context, part.title)
  let assert [Some(running)] = parts(world, lead.task)
  assert stop(world, running.conversation, worker.id) == 200
  let assert Ok(_) = sessions.confirm_stop(context.turns, worker.id, 1)
  let assert [Some(stopped)] = parts(world, lead.task)
  assert stopped.state == "stopped"
  board.say(world, stopped.conversation, "Go on from here")
  let #(again, _) = split.take(context, "Go on from here")
  let assert [Some(continued)] = parts(world, lead.task)
  assert continued.state == "stopped"
  assert continued.followup == Some("running")
  assert continued.live == Some(again.id)
}

pub fn another_member_sees_titles_only_test() -> Nil {
  use world <- split.with_board
  let context = world.context
  let lead = split.lead_of_bo(world)
  let part = split.part(support.fresh("Private"), "")
  split.splits(context, lead.turn, [part])
  let #(worker, _) = split.take(context, part.title)
  reply(context, worker, part)
  let body = board.read(world, lead.task)
  assert parts(world, lead.task) == [None]
  assert string.contains(body, part.title)
  assert !string.contains(body, "Halfway")
  assert !string.contains(body, "secret reasoning")
}

pub fn the_board_of_a_person_shows_the_split_of_their_chat_test() -> Nil {
  use world <- board.with_world
  let context = world.context
  let person = company_people.someone(world.database, "Alone")
  let question = support.fresh("Personal")
  let assert Ok(session) =
    context.conversations.open(person.id, question, support.fresh("s"))
  let assert Ok(_) =
    context.accept_message(session, support.fresh("k"), question, person.id)
  let #(turn, _) = split.take(context, question)
  let part = split.part(support.fresh("Own"), "")
  split.splits(context, turn, [part])
  let #(worker, _) = split.take(context, part.title)
  reply(context, worker, part)
  let handle = delegation.task_id(turn.id, "split", 0)
  let read =
    team_board_api.read(simulate.request(http.Get, "/"), context, person, [
      handle,
    ])
  assert read.status == 200
  let body = simulate.read_body(read)
  assert string.contains(body, "\"delegation\":{\"lead\":{")
  assert string.contains(body, "\"progress\":\"Halfway\"")
  assert !string.contains(body, "secret reasoning")
}
