//// A reply that the output limit cut and that calls no tool, through the
//// public file only.

import agent_loop.{type Completion, type TurnEntry}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/string

const note =
  "The output limit cut your last reply. It was not accepted as the final answer. Give a short, self-contained answer or make one tool call."

type Seen {
  Seen(
    result: agent_loop.TurnResult,
    /// The messages of every request as JSON.
    requests: List(String),
    records: List(List(TurnEntry)),
  )
}

fn cut(text: String) -> Completion {
  agent_loop.completion(text, "long thoughts", [], agent_loop.length_limit)
}

fn done() -> Completion {
  agent_loop.completion("done", "", [], agent_loop.stopped)
}

fn calls(number: Int, finish: agent_loop.Finish) -> Completion {
  let id = "r" <> int.to_string(number)
  let call = agent_loop.tool_call(id:, name: "read", arguments: "{}")
  agent_loop.completion("", "", [call], finish)
}

fn start() -> List(TurnEntry) {
  [agent_loop.said(agent_loop.user_message("go"))]
}

fn run(entries: List(TurnEntry), reply: fn(Int) -> Completion) -> Seen {
  let requests = process.new_subject()
  let records = process.new_subject()
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        process.send(requests, agent_loop.messages_json(request.messages))
        Ok(reply(request.number))
      },
      record: fn(_, entries, _) {
        process.send(records, entries)
        Ok(Nil)
      },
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
  let result = agent_loop.run_turn(ports, config, entries)
  Seen(result:, requests: received(requests), records: received(records))
}

fn received(subject: Subject(a)) -> List(a) {
  case process.receive(subject, within: 0) {
    Ok(item) -> [item, ..received(subject)]
    Error(Nil) -> []
  }
}

pub fn a_cut_reply_is_asked_again_and_never_the_answer_test() -> Nil {
  use text <- list.each(["", "half of an ans"])
  let seen =
    run(start(), fn(number) {
      case number {
        1 -> cut(text)
        _ -> done()
      }
    })
  assert seen.result.end == agent_loop.TurnFinished("done")
  let assert [first, second] = seen.requests
  assert !string.contains(first, note)
  assert string.contains(second, note)
  assert !string.contains(second, "long thoughts")
}

/// Otherwise a restart between them would take the cut text for the answer.
pub fn a_cut_reply_and_its_note_are_one_record_test() -> Nil {
  let seen =
    run(start(), fn(number) {
      case number {
        1 -> cut("half")
        _ -> done()
      }
    })
  let assert [[reply, told], _] = seen.records
  assert reply == agent_loop.said(agent_loop.assistant_message("half", "", []))
  assert is_note(told)

  let saved = list.append(start(), [reply, told])
  assert run(saved, fn(_) { done() }).result.end
    == agent_loop.TurnFinished("done")
}

fn is_note(entry: TurnEntry) -> Bool {
  let no = fn(_) { False }
  use message <- agent_loop.read_entry(entry, dispatched: no, held: no)
  agent_loop.read_message(
    message,
    system: no,
    user: string.starts_with(_, note),
    assistant: fn(_, _, _) { False },
    tool_result: fn(_, _, _) { False },
  )
}

pub fn the_fourth_cut_reply_in_a_row_fails_the_turn_test() -> Nil {
  let seen = run(start(), fn(_) { cut("half") })
  assert seen.result.end == agent_loop.TurnOutputLimitReached
  assert list.length(seen.requests) == 4
  assert list.length(seen.records) == 3
}

pub fn an_answer_after_three_cut_replies_finishes_the_turn_test() -> Nil {
  let seen =
    run(start(), fn(number) {
      case number <= 3 {
        True -> cut("")
        False -> done()
      }
    })
  assert seen.result.end == agent_loop.TurnFinished("done")
}

pub fn a_restart_does_not_count_from_the_beginning_test() -> Nil {
  let before = run(start(), fn(_) { cut("") })
  // The journal of an engine that died after two cut replies.
  let saved = list.take(before.result.entries, 5)
  let after = run(saved, fn(_) { cut("") })
  assert after.result.end == agent_loop.TurnOutputLimitReached
  assert list.length(after.requests) == 2
}

pub fn a_reply_with_calls_starts_the_count_again_test() -> Nil {
  use finish <- list.each([agent_loop.tool_use, agent_loop.length_limit])
  let seen =
    run(start(), fn(number) {
      case number {
        4 -> calls(number, finish)
        8 -> done()
        _ -> cut("")
      }
    })
  assert seen.result.end == agent_loop.TurnFinished("done")
  assert list.length(seen.requests) == 8
}
