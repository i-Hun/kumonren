//// A reply with neither words nor a call, through the public file only.

import agent_loop.{type Completion}
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/string

const note = "Your last reply was empty."

type Seen {
  Seen(
    result: agent_loop.TurnResult,
    /// The messages of every request as JSON.
    requests: List(String),
  )
}

fn reply(text: String) -> Completion {
  agent_loop.completion(text, "", [], agent_loop.stopped)
}

fn run(answer: fn(Int) -> Completion) -> Seen {
  let requests = process.new_subject()
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        process.send(requests, agent_loop.messages_json(request.messages))
        Ok(answer(request.number))
      },
      record: fn(_, _, _) { Ok(Nil) },
      execute: list.map(_, fn(call: agent_loop.ToolCall) {
        agent_loop.returned(call.id, "content")
      }),
      control: agent_loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: agent_loop.skip_batches,
    )
  let config =
    agent_loop.turn_config(
      tools: [agent_loop.shared_tool("read", "Read.", json.object([]))],
      request_limit: 20,
      context_window: 10_000,
      max_output_tokens: 1000,
    )
  let entries = [agent_loop.said(agent_loop.user_message("go"))]
  let result = agent_loop.run_turn(ports, config, entries)
  Seen(result:, requests: received(requests))
}

fn received(subject: Subject(a)) -> List(a) {
  case process.receive(subject, within: 0) {
    Ok(item) -> [item, ..received(subject)]
    Error(Nil) -> []
  }
}

pub fn an_empty_reply_is_asked_again_test() -> Nil {
  use text <- list.each(["", " \n"])
  let seen =
    run(fn(number) {
      case number {
        1 -> reply(text)
        _ -> reply("done")
      }
    })
  assert seen.result.end == agent_loop.TurnFinished("done")
  let assert [first, second] = seen.requests
  assert !string.contains(first, note)
  assert string.contains(second, note)
}

/// After three asks the turn ends as before: without an answer.
pub fn the_fourth_empty_reply_in_a_row_ends_the_turn_test() -> Nil {
  let seen = run(fn(_) { reply("") })
  assert seen.result.end == agent_loop.TurnFinished("")
  assert list.length(seen.requests) == 4
}
