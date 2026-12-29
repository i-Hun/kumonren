//// A single cursor for all ports: an otherwise valid action in the wrong
//// order is a difference too. Resume only from entries the loop reproduced.

import agent_loop.{type Message, type ToolCall, type TurnEntry}
import gleam/bool
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/result
import hub/replay/divergence.{type Divergence, Divergence}
import hub/replay/ending
import sessions

/// What the saved turn did next, and what it got back.
pub type Step {
  Ask(number: Int, maximum: Int, reply: agent_loop.Completion)
  Save(entries: List(TurnEntry), messages: List(Message))
  Execute(calls: List(ToolCall), reports: List(agent_loop.ToolReport))
}

/// `Interrupted` tells how many events matched before the turn was stopped.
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
    catalog: agent_loop.ToolCatalog,
    stop: ending.Stop,
    correction: Correction,
  )
}

/// Whether the run has taken a correction since it started or went on.
type Correction {
  Taken
  NotTaken
}

/// What became of a batch that the run wants to save.
type Recording {
  Recorded
  /// The saved turn was stopped here.
  StoppedBefore
}

/// How the turn ended in the hub.
type SavedEnd {
  StoppedByPerson
  EndedByItself
}

type Tape =
  Subject(Result(Cursor, Divergence))

fn wrong(cursor: Cursor, actual: divergence.Action) -> Divergence {
  let expected = case cursor.remaining {
    [Ask(..), ..] -> divergence.ModelRequest
    [Execute(..), ..] -> divergence.Dispatch
    [Save(..), ..] -> divergence.JournalWrite
    [] -> divergence.End
  }
  Divergence(cursor.step, divergence.OtherAction(expected:, actual:))
}

/// Keep the first error even if the loop tries to record after a bad dispatch.
fn consume(
  tape: Tape,
  next: fn(Cursor) -> Result(#(Cursor, a), Divergence),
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
  request: agent_loop.ModelRequest,
) -> Result(
  #(Cursor, Result(agent_loop.Completion, agent_loop.PortError)),
  Divergence,
) {
  case cursor.remaining {
    [Ask(number, maximum, reply), ..rest] -> {
      let mismatch = fn(field) {
        Error(Divergence(cursor.step, divergence.OtherField(field)))
      }
      case request.number == number, request.max_output_tokens == maximum {
        False, _ ->
          Error(Divergence(
            cursor.step,
            divergence.OtherNumber(expected: number, actual: request.number),
          ))
        _, False -> mismatch(divergence.OutputLimit)
        True, True -> {
          use <- bool.guard(
            request.tools != cursor.catalog.next,
            mismatch(divergence.Tools),
          )
          let expected =
            agent_loop.with_read_notices(request, list.reverse(cursor.messages))
          use <- bool.guard(
            request.messages != expected,
            mismatch(divergence.Messages),
          )
          let next = Cursor(..cursor, step: cursor.step + 1, remaining: rest)
          Ok(#(next, Ok(reply)))
        }
      }
    }
    [Save(..), ..] | [] if cursor.correction == Taken ->
      Ok(#(cursor, Error(agent_loop.denied("resume"))))
    _ -> Error(wrong(cursor, divergence.ModelRequest))
  }
}

fn kind(entry: TurnEntry) -> divergence.EntryKind {
  agent_loop.read_entry(
    entry,
    said: agent_loop.read_message(
      _,
      system: fn(_) { divergence.SystemMessage },
      user: fn(_) { divergence.UserMessage },
      assistant: fn(_, _, _) { divergence.AssistantMessage },
      tool_result: fn(_, _, _) { divergence.ToolResult },
    ),
    dispatched: fn(_) { divergence.DispatchMarker },
    held: fn(_) { divergence.HeldCall },
  )
}

fn changed(
  step: Int,
  position: Int,
  saved: List(TurnEntry),
  actual: List(TurnEntry),
) -> Divergence {
  case saved, actual {
    [a, ..before], [b, ..after] if a == b ->
      changed(step, position + 1, before, after)
    _, _ -> {
      let describe = fn(entries) {
        case entries {
          [] -> divergence.EndOfBatch
          [entry, ..] -> kind(entry)
        }
      }
      Divergence(
        step,
        divergence.OtherEntry(
          event: position + 1,
          expected: describe(saved),
          actual: describe(actual),
        ),
      )
    }
  }
}

/// Peek only at the next write. The journal retains user text, not inbox
/// sequence numbers, so use event positions as stable offline identities.
fn steering(tape: Tape) -> Result(List(#(Int, String)), agent_loop.PortError) {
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
  correction: Correction,
  saved_end: SavedEnd,
) -> Result(Nil, agent_loop.PortError) {
  // A real engine cannot append after a stop. In particular, do not invent
  // results for pending calls just because the loop wants to close them.
  let stored = {
    use cursor <- consume(tape)
    case cursor.remaining {
      [] if saved_end == StoppedByPerson ->
        Ok(#(Cursor(..cursor, stop: ending.Met), StoppedBefore))
      [Save(saved, messages), ..rest] -> {
        use <- bool.guard(
          position != cursor.position,
          Error(Divergence(
            cursor.step,
            divergence.OtherPosition(
              expected: cursor.position,
              actual: position,
            ),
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
            correction:,
            catalog: agent_loop.record_tools(cursor.catalog, saved),
            messages: list.fold(messages, cursor.messages, fn(acc, message) {
              [message, ..acc]
            }),
          )
        Ok(#(updated, Recorded))
      }
      _ -> Error(wrong(cursor, divergence.JournalWrite))
    }
  }
  case stored {
    Ok(Recorded) -> Ok(Nil)
    Ok(StoppedBefore) -> Error(agent_loop.denied("turn_stopped"))
    Error(error) -> Error(error)
  }
}

/// The journal stores call identity, not execution-only restrictions on reads.
fn same_calls(actual: List(ToolCall), saved: List(ToolCall)) -> Bool {
  case actual, saved {
    [], [] -> True
    [a, ..rest], [b, ..more] ->
      a.id == b.id
      && a.name == b.name
      && a.arguments == b.arguments
      && same_calls(rest, more)
    _, _ -> False
  }
}

fn execute(tape: Tape, calls: List(ToolCall)) -> List(agent_loop.ToolReport) {
  let checked = {
    use cursor <- consume(tape)
    case cursor.remaining {
      [Execute(saved, reports), ..rest] -> {
        use <- bool.guard(
          !same_calls(calls, saved),
          Error(Divergence(cursor.step, divergence.OtherCalls)),
        )
        Ok(#(Cursor(..cursor, step: cursor.step + 1, remaining: rest), reports))
      }
      _ -> Error(wrong(cursor, divergence.Dispatch))
    }
  }
  // execute has no error return; consume has already latched the divergence.
  case checked {
    Ok(reports) -> reports
    Error(_) -> []
  }
}

fn control(tape: Tape, saved_end: SavedEnd) -> agent_loop.Control {
  use <- bool.lazy_guard(saved_end == EndedByItself, agent_loop.continue_turn)
  let action = {
    use cursor <- consume(tape)
    case cursor.remaining {
      [] -> Ok(#(Cursor(..cursor, stop: ending.Met), agent_loop.stop_turn()))
      _ -> Ok(#(cursor, agent_loop.continue_turn()))
    }
  }
  case action {
    Ok(value) -> value
    Error(_) -> agent_loop.stop_turn()
  }
}

fn replay(
  tape: Tape,
  ports: agent_loop.TurnPorts,
  config: agent_loop.TurnConfig,
  entries: List(TurnEntry),
  saved_end: SavedEnd,
) -> Result(#(agent_loop.TurnResult, Cursor), Divergence) {
  let actual = agent_loop.run_turn(ports, config, entries)
  use cursor <- result.try(process.receive_forever(tape))
  // The limit can end the run before the model port sees the request.
  // Reset the flag on restart: only a new correction write can set it again.
  let resume = case
    cursor.correction == Taken && ending.may_resume(actual.end)
  {
    True ->
      case cursor.remaining {
        [] -> saved_end == StoppedByPerson
        [Save([_, ..] as saved, _), ..] ->
          list.all(saved, fn(entry) { kind(entry) == divergence.UserMessage })
        _ -> False
      }
    False -> False
  }
  use <- bool.guard(!resume, Ok(#(actual, cursor)))
  process.send(tape, Ok(Cursor(..cursor, correction: NotTaken)))
  replay(tape, ports, config, actual.entries, saved_end)
}

/// Runs the real turn loop with the saved steps in place of its ports, and
/// gives the first difference.
pub fn verify(
  opening: List(Message),
  config: agent_loop.TurnConfig,
  reports: List(String),
  steps: List(Step),
  terminal: sessions.State,
) -> Result(Outcome, Divergence) {
  let tape = process.new_subject()
  let initial = list.map(opening, agent_loop.said)
  let saved_end = case terminal == sessions.Stopped {
    True -> StoppedByPerson
    False -> EndedByItself
  }
  let cursor =
    Cursor(
      1,
      list.length(initial),
      steps,
      list.reverse(opening),
      agent_loop.tool_catalog(config.tools),
      ending.NotMet,
      NotTaken,
    )
  process.send(tape, Ok(cursor))
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        consume(tape, next_request(_, request)) |> result.flatten
      },
      record: fn(position, entries, corrections) {
        case corrections {
          [] -> record(tape, position, entries, NotTaken, saved_end)
          _ -> {
            let users =
              list.map(corrections, fn(message) {
                agent_loop.said(agent_loop.user_message(message.1))
              })
            record(
              tape,
              position,
              list.append(entries, users),
              Taken,
              saved_end,
            )
          }
        }
      },
      execute: execute(tape, _),
      control: fn() { control(tape, saved_end) },
      steering: fn() { steering(tape) },
      steer_policy: agent_loop.skip_batches,
    )
  let outcome = replay(tape, ports, config, initial, saved_end)
  use #(actual, cursor) <- result.try(outcome)
  use <- bool.guard(
    cursor.remaining != [],
    Error(wrong(cursor, divergence.End)),
  )
  let saved =
    list.flat_map(steps, fn(step) {
      case step {
        Save(entries, _) -> entries
        Ask(..) | Execute(..) -> []
      }
    })
  use <- bool.guard(
    actual.entries != list.append(initial, saved),
    Error(Divergence(cursor.step, divergence.OtherJournal)),
  )
  let verdict =
    ending.judge(terminal, actual.end, cursor.stop, reports, actual.entries)
  case verdict {
    ending.SameAnswer -> Ok(Finished)
    ending.SameStop -> Ok(Interrupted(cursor.position))
    ending.Differs(cause) -> Error(Divergence(cursor.step, cause))
  }
}
