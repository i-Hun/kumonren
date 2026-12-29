//// A card with a goal, the turns of its cycles and a judge that is a script.

import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context.{Context}
import hub/support
import hub/team_board/goal_loop
import hub/team_board_support.{type World, World} as board
import models
import people

/// The judge answers these contents in turn, and reports each send.
pub fn judged_by(
  world: World,
  answers: List(String),
  sends: Subject(String),
) -> World {
  judging(world, answers, fn(request) {
    process.send(sends, request.request_id)
  })
}

/// The same judge, but it reports what it was asked to read.
pub fn judged_reading(
  world: World,
  answers: List(String),
  inputs: Subject(String),
) -> World {
  judging(world, answers, fn(request) { process.send(inputs, request.input) })
}

fn judging(
  world: World,
  answers: List(String),
  seen: fn(models.Request) -> Nil,
) -> World {
  let scripts = process.new_subject()
  list.each(answers, process.send(scripts, _))
  let provider =
    models.provider(fn(request) {
      seen(request)
      let assert Ok(content) = process.receive(scripts, within: 0)
      let output =
        json.object([
          #("content", json.string(content)),
          #("tool_calls", json.preprocessed_array([])),
        ])
        |> json.to_string
      Ok(models.Answer(
        model: support.model,
        output:,
        input_tokens: 100,
        output_tokens: 10,
        cached_input_tokens: 0,
        cache_write_tokens: 0,
      ))
    })
  World(..world, context: Context(..world.context, provider: Some(provider)))
}

pub fn met() -> String {
  "{\"met\": true, \"gaps\": \"\"}"
}

pub fn not_met(gaps: String) -> String {
  json.to_string(
    json.object([#("met", json.bool(False)), #("gaps", json.string(gaps))]),
  )
}

/// Creates a card with this plan and starts it. Its criterion is unique and
/// stands in the message of every cycle.
pub fn started(world: World, plan: List(#(String, Json))) -> #(String, String) {
  let criterion = support.fresh("Criterion")
  let #(status, body) = create(world, criterion, plan)
  assert status == 200
  let id = board.text(body, ["task", "id"])
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  #(id, criterion)
}

pub fn create(
  world: World,
  criterion: String,
  plan: List(#(String, Json)),
) -> #(Int, String) {
  let plan = [
    #("mode", json.string("goal")),
    #("criterion", json.string(criterion)),
    ..plan
  ]
  board.post(world, board.board_path(world.team), support.fresh("k"), [
    #("title", json.string("Goal")),
    #("assignee", json.string("agent")),
    #("plan", json.object(plan)),
  ])
}

pub fn command() -> #(String, Json) {
  #("check_command", json.string("make test"))
}

/// The engine takes the turn of the next cycle. Gives also its message.
pub fn take(world: World, marker: String) -> #(support.Turn, String) {
  board.engine_takes(world, marker)
}

/// The engine ends the turn with an answer and, maybe, what the command gave.
pub fn finish(
  world: World,
  turn: support.Turn,
  answer: String,
  check: List(#(String, Json)),
) -> Nil {
  let body = [
    #(
      "answer",
      json.string(json.to_string(json.object([#("text", json.string(answer))]))),
    ),
    #("private_draft", json.string("")),
    ..check
  ]
  let #(status, reply) =
    support.call(world.context, turn, turn.token, "finish", "finish", body)
  assert #(status, string.contains(reply, "done")) == #(200, True)
  Nil
}

pub fn exited(code: Int, output: String) -> List(#(String, Json)) {
  [
    #(
      "check",
      json.object([
        #("exit_code", json.int(code)),
        #("output", json.string(output)),
      ]),
    ),
  ]
}

pub fn pass(world: World) -> Nil {
  goal_loop.pass(world.context)
}

pub fn verdicts(world: World, task: String) -> List(String) {
  let assert Ok(found) =
    json.parse(
      board.read(world, task),
      decode.at(
        ["cycles"],
        decode.list(decode.at(["verdict"], decode.optional(decode.string))),
      ),
    )
  list.map(found, option.unwrap(_, "open"))
}

pub fn reason(world: World, task: String) -> String {
  let assert Ok(found) =
    json.parse(
      board.read(world, task),
      decode.at(["stop_reason"], decode.optional(decode.string)),
    )
  option.unwrap(found, "")
}

/// The messages of the conversation of the first attempt.
pub fn messages(world: World, task: String) -> Int {
  list.length(board.turns(
    world,
    people.local_user.id,
    board.text(board.read(world, task), ["run", "conversation"]),
  ))
}
