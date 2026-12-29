import gleam/erlang/process
import gleam/json
import gleam/option.{Some}
import gleam/string
import hub/agent_quarantine
import hub/agent_support
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/support
import hub/team_board_support.{type World} as board
import models

fn target(world: World) -> String {
  let name = support.fresh("helper")
  let scope = "team/" <> world.team
  agent_support.publish(
    world.database,
    scope,
    name,
    1,
    "tools: [send]\n",
    "Check arithmetic.",
  )
  scope <> "/" <> name
}

fn ask(
  context: Context,
  turn: support.Turn,
  agent: String,
  question: String,
) -> #(Int, String) {
  let arguments =
    json.object([
      #("agent", json.string(agent)),
      #("question", json.string(question)),
    ])
    |> json.to_string
  support.call(context, turn, turn.token, "send", support.fresh("send"), [
    #("call_id", json.string("call-1")),
    #("tool", json.string("ask_agent")),
    #("arguments", json.string(arguments)),
  ])
}

fn answer() -> models.Answer {
  models.Answer(
    model: support.model,
    output: "{\"content\":\"Four\",\"reasoning\":\"secret reasoning\",\"tool_calls\":[],\"cut\":false}",
    input_tokens: 100,
    output_tokens: 10,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
  )
}

fn change(world: World, agent: String, blocked: Bool) -> Nil {
  let assert [_, team, name] = string.split(agent, "/")
  let revision = case blocked {
    True -> 0
    False -> 1
  }
  let assert Ok(_) =
    agent_quarantine.change(
      world.context,
      "team/" <> team,
      name,
      world.admin,
      "wrong answers",
      revision,
      blocked,
    )
  Nil
}

pub fn quarantine_denies_a_consultation_before_payment_test() -> Nil {
  use world <- board.with_world
  let agent = target(world)
  let sent = process.new_subject()
  let provider =
    models.provider(fn(_) {
      process.send(sent, True)
      Ok(answer())
    })
  let context = Context(..world.context, provider: Some(provider))
  let turn = support.claimed(context, support.fresh("blocked"))
  change(world, agent, True)
  let result = ask(context, turn, agent, "Two plus two?")
  assert process.receive(sent, 0) == Error(Nil)
  assert !string.contains(result.1, "Four")
  split.finish(context, turn, "Done")
}

pub fn release_does_not_revive_a_dispatched_consultation_test() -> Nil {
  use world <- board.with_world
  let agent = target(world)
  let sent = process.new_subject()
  let provider =
    models.provider(fn(_) {
      change(world, agent, True)
      process.send(sent, process.self())
      process.sleep(3000)
      process.send(sent, process.self())
      Ok(answer())
    })
  let context = Context(..world.context, provider: Some(provider))
  let turn = support.claimed(context, support.fresh("late"))
  let result = ask(context, turn, agent, "Two plus two?")
  let assert Ok(pid) = process.receive(sent, 0)
  assert !process.is_alive(pid)
  assert process.receive(sent, 0) == Error(Nil)
  change(world, agent, False)
  assert !string.contains(result.1, "Four")
  assert !string.contains(ask(context, turn, agent, "Two plus two?").1, "Four")
  split.finish(context, turn, "Done")
}
