//// The judge of a goal without a command reads what the attempt did.

import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history.{
  CallStarted, ModelReply, Said, System, ToolCall, ToolResult, User,
}
import hub/goal_support as goal
import hub/summary_evidence.{Action}
import hub/support
import hub/team_board/judge_actions
import hub/team_board_support as board
import pog
import storage

pub fn the_judge_reads_the_actions_of_the_judged_turn_test() -> Nil {
  use world <- board.with_world
  let inputs = process.new_subject()
  let world = goal.judged_reading(world, [goal.met()], inputs)
  let #(_, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  let tests = ToolCall("call-one", "bash", "{\"command\":\"make test\"}")
  let lost = ToolCall("call-two", "bash", "{\"command\":\"make deploy\"}")
  append(
    world.database,
    turn.id,
    "asked",
    [
      Said(System("secret system prompt")),
      Said(User("secret user words")),
      Said(ModelReply("secret draft", "secret reasoning", [tests, lost])),
      CallStarted("call-one"),
      CallStarted("call-two"),
    ],
    None,
  )
  append(
    world.database,
    turn.id,
    "returned",
    [Said(ToolResult("call-one", "7 passed, 1 failed", None))],
    reports("call-one", "errored"),
  )
  goal.finish(world, turn, "All tests pass", [])
  goal.pass(world)
  let assert Ok(input) = process.receive(inputs, 0)
  assert string.contains(input, "make test")
  assert string.contains(input, "7 passed, 1 failed")
  assert string.contains(input, "\\\"outcome\\\":\\\"failed\\\"")
  assert string.contains(input, "make deploy")
  assert string.contains(input, "\\\"outcome\\\":\\\"unknown\\\"")
  assert !string.contains(input, "secret")
  assert !string.contains(input, "call-one")
}

pub fn a_judge_of_a_turn_without_calls_is_told_so_test() -> Nil {
  use world <- board.with_world
  let inputs = process.new_subject()
  let world = goal.judged_reading(world, [goal.met()], inputs)
  let #(_, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Done", [])
  goal.pass(world)
  let assert Ok(input) = process.receive(inputs, 0)
  assert string.contains(input, "no tool actions were recorded")
}

pub fn the_same_answer_after_a_new_action_is_judged_again_test() -> Nil {
  use world <- board.with_world
  let inputs = process.new_subject()
  let world =
    goal.judged_reading(
      world,
      [goal.not_met("run the tests"), goal.met()],
      inputs,
    )
  let #(id, criterion) = goal.started(world, [])
  let #(first, _) = goal.take(world, criterion)
  goal.finish(world, first, "Tests pass", [])
  goal.pass(world)
  let #(second, _) = goal.take(world, criterion)
  let call = ToolCall("call", "bash", "{\"command\":\"make test\"}")
  append(
    world.database,
    second.id,
    "asked",
    [Said(ModelReply("", "", [call])), CallStarted("call")],
    None,
  )
  append(
    world.database,
    second.id,
    "returned",
    [Said(ToolResult("call", "8 passed", None))],
    reports("call", "returned"),
  )
  goal.finish(world, second, "Tests pass", [])
  goal.pass(world)
  assert goal.verdicts(world, id) == ["failed", "passed"]
  assert list.length(drain(inputs, [])) == 2
}

pub fn what_a_person_typed_stays_out_of_the_judge_request_test() -> Nil {
  use world <- board.with_world
  let inputs = process.new_subject()
  let world = goal.judged_reading(world, [goal.met()], inputs)
  let #(_, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  let ask = ToolCall("ask", "ask", "{\"question\":\"Which region?\"}")
  let search = ToolCall("find", "session_search", "{\"query\":\"region\"}")
  append(
    world.database,
    turn.id,
    "asked",
    [
      Said(ModelReply("", "", [ask, search])),
      CallStarted("ask"),
      CallStarted("find"),
    ],
    None,
  )
  append(
    world.database,
    turn.id,
    "answered",
    [Said(ToolResult("ask", "The person answered: my private words", None))],
    reports("ask", "returned"),
  )
  append(
    world.database,
    turn.id,
    "found",
    [Said(ToolResult("find", "[{\"snippet\":\"my private words\"}]", None))],
    reports("find", "returned"),
  )
  goal.finish(world, turn, "Done", [])
  goal.pass(world)
  let assert Ok(input) = process.receive(inputs, 0)
  assert string.contains(input, "Which region?")
  assert string.contains(
    input,
    "the person did answer; the text of the answer is not shown",
  )
  assert !string.contains(input, "my private words")
}

pub fn a_question_nobody_answered_reaches_the_judge_as_it_is_test() -> Nil {
  let lapsed =
    "Nobody answered before the deadline. Go on with your default: eu"
  let unasked =
    "Your person lets you decide this yourself, so nobody was asked."
  use input <- judged_after([#("ask", "{}", lapsed), #("ask", "{}", unasked)])
  assert string.contains(input, lapsed)
  assert string.contains(input, unasked)
}

pub fn the_quote_of_a_mode_change_stays_out_of_the_judge_request_test() -> Nil {
  let arguments = "{\"mode\":\"full\",\"quote\":\"my private words\"}"
  use input <- judged_after([#("conversation_mode", arguments, "recorded")])
  assert string.contains(input, "\\\\\\\"mode\\\\\\\":\\\\\\\"full\\\\\\\"")
  assert !string.contains(input, "my private words")
}

/// What the judge is asked after a turn with these calls: name, arguments and
/// result of each.
fn judged_after(
  calls: List(#(String, String, String)),
  check: fn(String) -> Nil,
) -> Nil {
  use world <- board.with_world
  let inputs = process.new_subject()
  let world = goal.judged_reading(world, [goal.met()], inputs)
  let #(_, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  list.index_map(calls, fn(made, number) {
    let id = "call-" <> int.to_string(number)
    let call = ToolCall(id, made.0, made.1)
    append(
      world.database,
      turn.id,
      "asked",
      [Said(ModelReply("", "", [call])), CallStarted(id)],
      None,
    )
    append(
      world.database,
      turn.id,
      "returned",
      [Said(ToolResult(id, made.2, None))],
      reports(id, "returned"),
    )
  })
  goal.finish(world, turn, "The person confirmed", [])
  goal.pass(world)
  let assert Ok(input) = process.receive(inputs, 0)
  check(input)
}

pub fn the_judge_of_a_later_cycle_sees_earlier_actions_test() -> Nil {
  use world <- board.with_world
  let inputs = process.new_subject()
  let world =
    goal.judged_reading(
      world,
      [goal.not_met("write the summary"), goal.met()],
      inputs,
    )
  let #(id, criterion) = goal.started(world, [])
  let #(first, _) = goal.take(world, criterion)
  let call = ToolCall("call", "bash", "{\"command\":\"make test\"}")
  append(
    world.database,
    first.id,
    "asked",
    [Said(ModelReply("", "", [call])), CallStarted("call")],
    None,
  )
  append(
    world.database,
    first.id,
    "returned",
    [Said(ToolResult("call", "8 passed", None))],
    reports("call", "returned"),
  )
  goal.finish(world, first, "Tests pass", [])
  goal.pass(world)
  let #(second, _) = goal.take(world, criterion)
  goal.finish(world, second, "Tests pass, here is the summary", [])
  goal.pass(world)
  assert goal.verdicts(world, id) == ["failed", "passed"]
  let assert Ok(_) = process.receive(inputs, 0)
  let assert Ok(input) = process.receive(inputs, 0)
  assert string.contains(input, "make test")
  assert string.contains(input, "\\\"cycle\\\":\\\"earlier\\\"")
}

pub fn a_long_digest_keeps_the_newest_actions_and_says_so_test() -> Nil {
  let actions =
    int.range(from: 1, to: 101, with: [], run: fn(found, number) {
      let name = "tool-" <> int.to_string(number) <> "."
      let arguments = string.repeat("a", 1000)
      let output = "start " <> string.repeat("o", 1000) <> " 3 tests failed"
      [Action(name, arguments, "returned", Some(output)), ..found]
    })
    |> list.reverse
  let digest = judge_actions.render([], actions)
  assert string.length(digest) <= 16_000
  assert string.contains(digest, "tool-100.")
  assert !string.contains(digest, "tool-1.")
  assert string.contains(digest, "the digest is cut")
  assert !string.contains(digest, "\"omitted_older_actions\":0")
  assert string.contains(digest, "start ")
  assert string.contains(digest, " 3 tests failed")
  assert string.contains(digest, "(cut)")
  assert !string.contains(digest, string.repeat("a", 400))
}

pub fn the_judge_reads_the_mode_of_every_level_test() -> Nil {
  list.each(["ask", "limited", "full", "yolo", "normal"], fn(mode) {
    let arguments = "{\"mode\":\"" <> mode <> "\",\"quote\":\"secret words\"}"
    let action =
      Action("conversation_mode", arguments, "returned", Some("saved"))
    let digest = judge_actions.render([], [action])
    assert string.contains(digest, "\\\"mode\\\":\\\"" <> mode <> "\\\"")
    assert !string.contains(digest, "secret words")
  })
}

fn drain(inputs: process.Subject(String), found: List(String)) -> List(String) {
  case process.receive(inputs, 0) {
    Ok(input) -> drain(inputs, [input, ..found])
    Error(Nil) -> found
  }
}

fn reports(call: String, outcome: String) -> Option(String) {
  let row =
    json.object([
      #("call_id", json.string(call)),
      #("outcome", json.string(outcome)),
    ])
  Some(
    "v1:"
    <> json.to_string(
      json.object([
        #("kind", json.string("reports")),
        #("reports", json.preprocessed_array([row])),
      ]),
    ),
  )
}

fn append(
  db: pog.Connection,
  turn: String,
  key: String,
  events: List(history.Event),
  replay: Option(String),
) -> Nil {
  let saved = {
    use tx <- storage.transaction(db, fn(_) { history.TryAgain })
    history.record_batch(tx, turn, support.fresh(key), events, replay)
  }
  let assert Ok(history.Written) = saved
  Nil
}
