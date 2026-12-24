//// A single cursor for all ports: an otherwise valid action in the wrong
//// order is a difference too. Resume only from entries the loop reproduced.

import agent_loop.{type Message, type ToolCall, type TurnEntry}
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import hub/answer
import sessions

pub type Step {
  Ask(number: Int, maximum: Int, reply: agent_loop.Completion)
  Save(entries: List(TurnEntry), messages: List(Message))
  Execute(calls: List(ToolCall), reports: List(agent_loop.ToolReport))
}

pub type Outcome {
  Finished
  Interrupted(position: Int)
}

type Cursor {
  Cursor(
    step: Int,
    position: Int,
    remaining: List(Step),
    messages: List(Message),
    stopped: Bool,
    corrected: Bool,
  )
}

type Tape =
  Subject(Result(Cursor, String))

pub fn difference(step: Int, expected: String, actual: String) -> String {
  "step "
  <> int.to_string(step)
  <> ": expected "
  <> expected
  <> "; actual "
  <> actual
}

fn wrong(cursor: Cursor, actual: String) -> String {
  let expected = case cursor.remaining {
    [Ask(..), ..] -> "model request"
    [Execute(..), ..] -> "dispatch"
    [Save(..), ..] -> "journal write"
    [] -> "end"
  }
  difference(cursor.step, expected, actual)
}

/// Keep the first error even if the loop tries to record after a bad dispatch.
fn consume(
  tape: Tape,
  next: fn(Cursor) -> Result(#(Cursor, a), String),
) -> Result(a, agent_loop.PortError) {
  case result.try(process.receive_forever(tape), next) {
    Ok(#(cursor, value)) -> {
      process.send(tape, Ok(cursor))
      Ok(value)
    }
    Error(error) -> {
      process.send(tape, Error(error))
      Error(agent_loop.denied("diverged"))
    }
  }
}

fn next_request(
  cursor: Cursor,
  config: agent_loop.TurnConfig,
  request: agent_loop.ModelRequest,
) {
  case cursor.remaining {
    [Ask(number, maximum, reply), ..rest] -> {
      let mismatch = fn(field) {
        Error(difference(
          cursor.step,
          "saved request " <> field,
          "different " <> field,
        ))
      }
      case request.number == number, request.max_output_tokens == maximum {
        False, _ ->
          Error(difference(
            cursor.step,
            "request " <> int.to_string(number),
            "request " <> int.to_string(request.number),
          ))
        _, False -> mismatch("output limit")
        True, True -> {
          use <- bool.guard(request.tools != config.tools, mismatch("tools"))
          use <- bool.guard(
            request.messages != list.reverse(cursor.messages),
            mismatch("messages"),
          )
          let next = Cursor(..cursor, step: cursor.step + 1, remaining: rest)
          Ok(#(next, Ok(reply)))
        }
      }
    }
    [Save(..), ..] | [] if cursor.corrected ->
      Ok(#(cursor, Error(agent_loop.denied("resume"))))
    _ -> Error(wrong(cursor, "model request"))
  }
}

fn kind(entry: TurnEntry) -> String {
  agent_loop.read_entry(
    entry,
    said: agent_loop.read_message(
      _,
      system: fn(_) { "system" },
      user: fn(_) { "user" },
      assistant: fn(_, _, _) { "assistant" },
      tool_result: fn(_, _, _) { "tool result" },
    ),
    dispatched: fn(_) { "dispatch marker" },
    held: fn(_) { "held call" },
  )
}

fn changed(
  step: Int,
  position: Int,
  saved: List(TurnEntry),
  actual: List(TurnEntry),
) -> String {
  case saved, actual {
    [a, ..before], [b, ..after] if a == b ->
      changed(step, position + 1, before, after)
    _, _ -> {
      let describe = fn(entries) {
        case entries {
          [] -> "end of batch"
          [entry, ..] -> kind(entry)
        }
      }
      difference(
        step,
        "event " <> int.to_string(position + 1) <> " " <> describe(saved),
        describe(actual) <> " (kind or content differs)",
      )
    }
  }
}

/// Peek only at the next write. The journal retains user text, not inbox
/// sequence numbers, so use event positions as stable offline identities.
fn steering(tape: Tape) {
  use cursor <- consume(tape)
  case cursor.remaining {
    [Save(_, messages), ..] -> {
      let reversed =
        list.index_fold(messages, [], fn(acc, message, index) {
          agent_loop.read_message(
            message,
            system: fn(_) { acc },
            user: fn(text) { [#(cursor.position + index + 1, text), ..acc] },
            assistant: fn(_, _, _) { acc },
            tool_result: fn(_, _, _) { acc },
          )
        })
      Ok(#(cursor, list.reverse(reversed)))
    }
    _ -> Ok(#(cursor, []))
  }
}

fn record(
  tape: Tape,
  position: Int,
  entries: List(TurnEntry),
  corrected: Bool,
) {
  // A real engine cannot append after a stop. In particular, do not invent
  // results for pending calls just because the loop wants to close them.
  let stored = {
    use cursor <- consume(tape)
    case cursor.remaining {
      [] if cursor.stopped -> Ok(#(cursor, False))
      [Save(saved, messages), ..rest] -> {
        use <- bool.guard(
          position != cursor.position,
          Error(difference(
            cursor.step,
            "position " <> int.to_string(cursor.position),
            "position " <> int.to_string(position),
          )),
        )
        use <- bool.lazy_guard(entries != saved, fn() {
          Error(changed(cursor.step, position, saved, entries))
        })
        let updated =
          Cursor(
            ..cursor,
            step: cursor.step + 1,
            position: position + list.length(saved),
            remaining: rest,
            corrected:,
            messages: list.fold(messages, cursor.messages, fn(acc, message) {
              [message, ..acc]
            }),
          )
        Ok(#(updated, True))
      }
      _ -> Error(wrong(cursor, "journal write"))
    }
  }
  case stored {
    Ok(True) -> Ok(Nil)
    Ok(False) -> Error(agent_loop.denied("turn_stopped"))
    Error(error) -> Error(error)
  }
}

fn execute(tape: Tape, calls: List(ToolCall), stopping: Bool) {
  let checked = {
    use cursor <- consume(tape)
    case cursor.remaining {
      [Execute(saved, reports), ..rest] -> {
        use <- bool.guard(
          calls != saved,
          Error(difference(
            cursor.step,
            "saved dispatch batch",
            "different call identity or order",
          )),
        )
        let stopped = stopping && rest == [] && reports == []
        Ok(#(
          Cursor(..cursor, step: cursor.step + 1, remaining: rest, stopped:),
          reports,
        ))
      }
      _ -> Error(wrong(cursor, "dispatch"))
    }
  }
  // execute has no error return; consume has already latched the divergence.
  case checked {
    Ok(reports) -> reports
    Error(_) -> []
  }
}

fn control(tape: Tape, stopping: Bool) {
  use <- bool.lazy_guard(!stopping, agent_loop.continue_turn)
  let action = {
    use cursor <- consume(tape)
    case cursor.remaining {
      [] -> Ok(#(Cursor(..cursor, stopped: True), agent_loop.stop_turn()))
      _ -> Ok(#(cursor, agent_loop.continue_turn()))
    }
  }
  case action {
    Ok(value) -> value
    Error(_) -> agent_loop.stop_turn()
  }
}

fn replay(tape: Tape, ports, config, entries, stopping) {
  let actual = agent_loop.run_turn(ports, config, entries)
  use cursor <- result.try(process.receive_forever(tape))
  // The limit can end the run before the model port sees the request.
  // Reset the flag on restart: only a new correction write can set it again.
  let resume = case actual.end {
    agent_loop.TurnModelDenied("resume")
      | agent_loop.TurnRequestLimitReached
      if cursor.corrected
    ->
      case cursor.remaining {
        [] -> stopping
        [Save([_, ..] as saved, _), ..] ->
          list.all(saved, fn(entry) { kind(entry) == "user" })
        _ -> False
      }
    _ -> False
  }
  use <- bool.guard(!resume, Ok(#(actual, cursor)))
  process.send(tape, Ok(Cursor(..cursor, corrected: False)))
  replay(tape, ports, config, actual.entries, stopping)
}

pub fn verify(
  opening: List(Message),
  config: agent_loop.TurnConfig,
  reports: List(String),
  steps: List(Step),
  terminal: sessions.State,
) -> Result(Outcome, String) {
  let tape = process.new_subject()
  let initial = list.map(opening, agent_loop.said)
  let stopping = terminal == sessions.Stopped
  let cursor =
    Cursor(1, list.length(initial), steps, list.reverse(opening), False, False)
  process.send(tape, Ok(cursor))
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        consume(tape, next_request(_, config, request)) |> result.flatten
      },
      record: fn(position, entries, corrections) {
        case corrections {
          [] -> record(tape, position, entries, False)
          _ -> {
            let users =
              list.map(corrections, fn(message) {
                agent_loop.said(agent_loop.user_message(message.1))
              })
            record(tape, position, list.append(entries, users), True)
          }
        }
      },
      execute: execute(tape, _, stopping),
      control: fn() { control(tape, stopping) },
      steering: fn() { steering(tape) },
      finish_batches: False,
    )
  let outcome = replay(tape, ports, config, initial, stopping)
  use #(actual, cursor) <- result.try(outcome)
  use <- bool.guard(cursor.remaining != [], Error(wrong(cursor, "end")))
  let saved =
    list.flat_map(steps, fn(step) {
      case step {
        Save(entries, _) -> entries
        _ -> []
      }
    })
  use <- bool.guard(
    actual.entries != list.append(initial, saved),
    Error(difference(cursor.step, "saved journal", "different final journal")),
  )
  case terminal, actual.end, cursor.stopped {
    sessions.Stopped, agent_loop.TurnStopped, True ->
      Ok(Interrupted(cursor.position))
    sessions.Stopped, agent_loop.TurnJournalLost(error), True ->
      case agent_loop.denied_code(error) {
        Ok("turn_stopped") -> Ok(Interrupted(cursor.position))
        _ -> Error(difference(cursor.step, "stop", "journal failure"))
      }
    // A stop can reach the hub after the last journal write but before finish.
    sessions.Stopped, agent_loop.TurnFinished(_), False ->
      Ok(Interrupted(cursor.position))
    sessions.Done(body, draft), agent_loop.TurnFinished(text), False -> {
      case final_answer(reports, actual.entries, text) == Ok(#(body, draft)) {
        True -> Ok(Finished)
        False ->
          Error(difference(
            cursor.step,
            "saved answer",
            "different final result",
          ))
      }
    }
    sessions.Stopped, _, _ ->
      Error(difference(cursor.step, "stop", "other result"))
    _, _, _ -> Error(difference(cursor.step, "finished", "other result"))
  }
}

fn final_answer(reports: List(String), entries: List(TurnEntry), text: String) {
  case reports {
    [] -> {
      let body = json.object([#("text", json.string(text))]) |> json.to_string
      case string.trim(text) {
        "" -> Error(Nil)
        _ -> Ok(#(body, ""))
      }
    }
    [a, b] -> {
      let task = agent_loop.task(report_a: a, report_b: b)
      use checked <- result.try(
        agent_loop.report_answer(task, entries:, text:)
        |> result.replace_error(Nil),
      )
      use normalized <- result.map(
        answer.normalize(agent_loop.answer_json(checked)),
      )
      #(normalized, checked.draft)
    }
    _ -> Error(Nil)
  }
}
