//// One claimed turn, from its first step or the one where another engine left
//// it, to `finish`, `fail` or `stopped`.

import agent_loop.{type PortError, type Task, type TurnEntry}
import engine/hub_client.{type Send, type Turn}
import engine/journal
import engine/model
import engine/renewal
import engine/tools
import gleam/list
import gleam/result

pub type End {
  Answered
  /// The turn failed and the hub knows it.
  Failed(code: String)
  /// The hub gave the turn to another engine, or will: nothing was stored.
  ClaimLost
  /// A person stopped the turn and the hub knows that the engine stopped too.
  Stopped
  /// The hub did not confirm the end: the turn may still run there. It closes a
  /// stopped one itself when the lease ends.
  Unconfirmed
}

/// The hub holds the limit of a turn; this one only ends a loop without it.
const request_limit = 100

/// How often a running batch of calls is looked at.
const poll_ms = 1000

pub fn run(send: Send, turn: Turn, model_pause_ms: Int) -> End {
  let end = {
    use <- renewal.during(send, turn)
    work(send, turn, model_pause_ms)
  }
  case end {
    // Outside the work, so that a renewal cannot interrupt the report.
    renewal.Interrupted | renewal.Finished(Stopped) -> confirm(send, turn)
    renewal.Finished(end) -> end
  }
}

fn confirm(send: Send, turn: Turn) -> End {
  case hub_client.stopped(send, turn) {
    Ok(Nil) -> Stopped
    Error(error) -> ended_without(error, fn() { Unconfirmed })
  }
}

/// `Stopped` means here and below that the hub refused a request because of a
/// stop; `run` confirms it.
fn work(send: Send, turn: Turn, model_pause_ms: Int) -> End {
  case turn.reports {
    [report_a, report_b] -> {
      let task = agent_loop.task(report_a:, report_b:)
      case opened(send, turn, task) {
        Ok(entries) -> continue(send, turn, task, entries, model_pause_ms)
        Error(error) -> without_journal(send, turn, error)
      }
    }
    _ -> give_up(send, turn, "no_reports")
  }
}

/// The journal of the turn. A new turn gets its first messages.
fn opened(
  send: Send,
  turn: Turn,
  task: Task,
) -> Result(List(TurnEntry), PortError) {
  use entries <- result.try(journal.read(send, turn))
  case entries {
    [] -> {
      let opening = list.map(agent_loop.report_messages(task), agent_loop.said)
      journal.record(send, turn, 0, opening) |> result.replace(opening)
    }
    [_, ..] -> Ok(entries)
  }
}

fn continue(
  send: Send,
  turn: Turn,
  task: Task,
  entries: List(TurnEntry),
  model_pause_ms: Int,
) -> End {
  let ports =
    agent_loop.turn_ports(
      complete: model.complete(send, turn, _, model_pause_ms),
      record: fn(position, entries) {
        journal.record(send, turn, position, entries)
      },
      execute: agent_loop.execute_in_processes(
        tools.run(send, turn, task, _),
        fn() { False },
        poll_ms,
      ),
      // A stop needs no port: the hub refuses the next request of the loop,
      // and a renewal interrupts the loop with its running calls. Nothing
      // pauses or steers a turn yet.
      control: agent_loop.continue_turn,
      steering: fn() { [] },
      follow_up: fn() { [] },
    )
  // The hub plans the context and sets the output limit of its route, so the
  // estimate of the loop has nothing to say here.
  let config =
    agent_loop.turn_config(
      tools: tools.all(task),
      request_limit:,
      context_window: 0,
      max_output_tokens: 0,
    )
  let result = agent_loop.run_turn(ports, config, entries)
  case result.end {
    agent_loop.TurnFinished(text) ->
      answer(send, turn, task, result.entries, text)
    agent_loop.TurnBudgetExhausted(code) -> give_up(send, turn, code)
    agent_loop.TurnRequestLimitReached ->
      give_up(send, turn, "turn_request_limit_reached")
    agent_loop.TurnContextTooLarge -> give_up(send, turn, "context_too_large")
    agent_loop.TurnModelUnavailable -> give_up(send, turn, "model_unavailable")
    agent_loop.TurnModelDenied(code) if code == model.hub_unavailable ->
      Unconfirmed
    // Before the model request or its summary. There is nothing to fail.
    agent_loop.TurnModelDenied("turn_stopped") | agent_loop.TurnStopped ->
      Stopped
    agent_loop.TurnModelDenied(code) -> give_up(send, turn, code)
    agent_loop.TurnJournalLost(error) -> without_journal(send, turn, error)
    // The turn stays open in the hub. No port of ours asks for these ends yet.
    agent_loop.TurnPaused | agent_loop.TurnWaitingForHuman -> Unconfirmed
  }
}

fn answer(
  send: Send,
  turn: Turn,
  task: Task,
  entries: List(TurnEntry),
  text: String,
) -> End {
  case agent_loop.report_answer(task, entries:, text:) {
    Error(refusal) -> give_up(send, turn, agent_loop.refusal_code(refusal))
    Ok(answer) ->
      case hub_client.finish(send, turn, answer) {
        Ok(Nil) -> Answered
        // The hub refused the end, so the turn would stay open.
        Error(error) ->
          ended_without(error, fn() { give_up(send, turn, "answer_refused") })
      }
  }
}

/// Without a record nothing more may be done. The next engine continues from
/// what was stored, unless the hub refuses the record itself.
fn without_journal(send: Send, turn: Turn, error: PortError) -> End {
  ended_without(error, fn() { give_up(send, turn, "journal_refused") })
}

fn give_up(send: Send, turn: Turn, code: String) -> End {
  case hub_client.fail(send, turn, code) {
    Ok(Nil) -> Failed(code)
    Error(error) -> ended_without(error, fn() { Unconfirmed })
  }
}

/// The end of a turn whose report did not succeed.
fn ended_without(error: PortError, otherwise refused: fn() -> End) -> End {
  case agent_loop.denied_code(error) {
    Error(Nil) -> Unconfirmed
    Ok("claim_lost") -> ClaimLost
    Ok("turn_stopped") -> Stopped
    Ok(_) -> refused()
  }
}
