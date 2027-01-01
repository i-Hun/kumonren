//// One claimed turn, from its first step or the one where another engine left
//// it, to `finish`, `fail` or `stopped`.

import agent_loop.{type PortError, type TurnEntry}
import engine/assignment.{type Assignment}
import engine/commands
import engine/comparison
import engine/hub_client.{type Send, type Turn}
import engine/launcher.{type Launcher}
import engine/model
import engine/personal
import engine/project_context
import engine/renewal
import engine/sandbox
import engine/script
import engine/sending
import engine/turn_opening
import engine/turn_ports
import engine/turn_token
import engine/worktree_claim
import engine/worktree_scope
import engine/worktree_turn
import gleam/bool
import gleam/erlang/process
import gleam/option.{type Option, None, Some}

/// How this engine's part of the turn ended.
pub type End {
  Answered
  /// The last step is durable. Relinquish the lease outside the renewal loop.
  Handoff
  /// A call waits for a person. No engine keeps the turn while it does.
  Waiting
  /// The turn failed and the hub knows it.
  Failed(code: String)
  /// The hub gave the turn to another engine, or will: nothing was stored.
  ClaimLost
  /// A person stopped the turn and the hub knows that the engine stopped too.
  Stopped
  /// The hub did not confirm the end, or a command of a stopped turn did not end
  /// in time: the turn may still run there. The hub closes a stopped one itself
  /// when the lease ends.
  Unconfirmed
}

type Settings {
  Settings(
    model_pause_ms: Int,
    steer_policy: agent_loop.SteerPolicy,
    draining: fn() -> Bool,
    /// Runs the check command of a goal, after the model is done.
    check: fn() -> Result(Option(hub_client.Checked), PortError),
    /// Runs the script of a trigger, before a new turn begins.
    script: fn() -> script.Scripted,
    /// What the working directory adds to a new message.
    context: fn() -> Option(String),
  )
}

/// How long a person waits at most until the commands of a stopped turn end.
const stop_limit_ms = 30_000

/// Works on the turn until it ends or this engine has to let it go. `Answered`,
/// `Failed` and `Stopped` mean that the hub has confirmed the end.
pub fn run(
  send: Send,
  turn: Turn,
  pause_ms: Int,
  steer_policy policy: agent_loop.SteerPolicy,
  draining draining: fn() -> Bool,
  launcher_wait_ms launcher_wait_ms: Int,
  stops stops: Option(process.Name(Nil)),
) -> End {
  use send, token <- turn_token.during(turn.token, send)
  let connect = launcher.http(_, turn.id, token, launcher_wait_ms)
  run_at(send, connect, turn, pause_ms, stop_limit_ms, policy, draining, stops)
}

/// `connect` gives the launcher of the one sandbox that the hub named.
pub fn run_with(
  send: Send,
  connect: fn(hub_client.Sandbox) -> Launcher,
  turn: Turn,
  model_pause_ms pause_ms: Int,
  stop_limit_ms stop_limit_ms: Int,
  steer_policy policy: agent_loop.SteerPolicy,
  draining draining: fn() -> Bool,
) -> End {
  use send, _ <- turn_token.during(turn.token, send)
  run_at(send, connect, turn, pause_ms, stop_limit_ms, policy, draining, None)
}

fn run_at(
  send: Send,
  connect: fn(hub_client.Sandbox) -> Launcher,
  turn: Turn,
  model_pause_ms: Int,
  stop_limit_ms: Int,
  steer_policy: agent_loop.SteerPolicy,
  draining: fn() -> Bool,
  stops: Option(process.Name(Nil)),
) -> End {
  let settings =
    Settings(
      model_pause_ms:,
      steer_policy:,
      draining:,
      check: fn() { Ok(None) },
      script: fn() { script.without_sandbox(turn) },
      context: fn() { None },
    )
  let nothing_runs = fn() { Ok(Nil) }
  let request = worktree_claim.requested(turn.worktree)
  case turn.reports, turn.sandbox {
    [report_a, report_b], _ -> {
      use tool_send <- conduct(send, turn, stops, nothing_runs)
      let task = agent_loop.task(report_a:, report_b:)
      let assignment = comparison.assignment(tool_send, turn, task)
      work(send, turn, assignment, settings)
    }
    [], Some(sandbox) -> {
      let launcher = connect(sandbox)
      // A normal journal may have commands left open by an earlier engine.
      // A switch tracks its one shell operation directly through this door.
      let door =
        commands.start(open: case request {
          None -> 1
          Some(_) -> 0
        })
      let end = {
        use tool_send <- conduct(send, turn, stops, fn() {
          sandbox.silence(launcher, door, stop_limit_ms)
        })
        before_model(
          send,
          turn,
          request,
          Some(#(launcher, door)),
          draining,
          fn() {
            let scope = worktree_scope.of_turn(turn, launcher, door)
            let prefix = worktree_scope.prefix(scope)
            let check = fn() {
              script.check(send, turn, launcher, door, prefix)
            }
            let script = fn() { script.run(turn, launcher, door, prefix) }
            let context = fn() {
              // A command argument is not a request to resolve @-references.
              let source = case request {
                Some(_) -> hub_client.Turn(..turn, question: "")
                None -> turn
              }
              project_context.read(source, launcher, door, prefix)
            }
            #(
              personal.assignment(tool_send, turn, launcher, door, scope),
              Settings(..settings, check:, script:, context:),
            )
          },
        )
      }
      commands.end(door)
      end
    }
    [], None -> {
      use tool_send <- conduct(send, turn, stops, nothing_runs)
      before_model(send, turn, request, None, draining, fn() {
        let context = fn() {
          case request {
            Some(_) -> None
            None -> project_context.without_sandbox(turn)
          }
        }
        #(
          personal.without_sandbox(tool_send, turn),
          Settings(..settings, context:),
        )
      })
    }
    _, _ -> {
      use _ <- conduct(send, turn, stops, nothing_runs)
      case draining() {
        True -> Handoff
        False -> give_up(send, turn, "no_reports")
      }
    }
  }
}

fn before_model(
  send: Send,
  turn: Turn,
  request: Option(#(String, worktree_claim.Request)),
  connected: Option(#(Launcher, commands.Commands)),
  draining: fn() -> Bool,
  prepare: fn() -> #(Assignment, Settings),
) -> End {
  use <- bool.guard(draining(), Handoff)
  let next = fn(prepared) {
    let #(assignment, settings) = option.lazy_unwrap(prepared, prepare)
    work(send, turn, assignment, settings)
  }
  case request {
    None -> next(None)
    Some(#(key, command)) -> {
      let opening = fn() {
        let #(assignment, settings) as ready = prepare()
        #(
          turn_opening.messages(assignment, settings.context, [], None),
          turn_opening.config(assignment),
          ready,
        )
      }
      case worktree_turn.run(send, turn, key, command, connected, opening) {
        Ok(worktree_turn.Finished) -> Answered
        Ok(worktree_turn.Continue(prepared)) -> {
          // A correction can resume a journal with outstanding sandbox calls.
          let _ = option.map(connected, fn(box) { commands.enter(box.1) })
          next(prepared)
        }
        Error(error) -> ended_without(error, fn() { Unconfirmed })
      }
    }
  }
}

/// `silence` succeeds when nothing of the turn runs any more. The hub hears of a
/// stop only then.
fn conduct(
  send: Send,
  turn: Turn,
  stops: Option(process.Name(Nil)),
  silence: fn() -> Result(Nil, sandbox.NotSilent),
  work: fn(Send) -> End,
) -> End {
  let gives_up_claim = fn(end) { end == Handoff || end == Waiting }
  let end = case renewal.during(send, turn, work, gives_up_claim, stops) {
    renewal.Interrupted -> Stopped
    renewal.ClaimLost -> ClaimLost
    renewal.Finished(end) ->
      case end {
        Handoff -> put_down(Handoff, hub_client.release(send, turn))
        Waiting -> put_down(Waiting, sending.wait(send, turn))
        Answered | Failed(_) | ClaimLost | Stopped | Unconfirmed -> end
      }
  }
  // Stop may also win the race with release or wait.
  case end {
    Stopped ->
      case silence() {
        Ok(Nil) -> put_down(Stopped, hub_client.stopped(send, turn))
        Error(_) -> Unconfirmed
      }
    Answered | Handoff | Waiting | Failed(_) | ClaimLost | Unconfirmed -> end
  }
}

fn put_down(end: End, reported: Result(Nil, PortError)) -> End {
  case reported {
    Ok(Nil) -> end
    Error(error) -> ended_without(error, fn() { Unconfirmed })
  }
}

/// `Stopped` means here and below that the hub refused a request because of a
/// stop; `run` confirms it.
fn work(
  send: Send,
  turn: Turn,
  assignment: Assignment,
  settings: Settings,
) -> End {
  use <- bool.guard(settings.draining(), Handoff)
  let config = turn_opening.config(assignment)
  case
    turn_opening.read(
      send,
      turn,
      assignment,
      config,
      settings.script,
      settings.context,
    )
  {
    Ok(#(entries, None)) ->
      continue(send, turn, assignment, config, entries, settings)
    Ok(#(entries, Some(text))) -> {
      use <- answer(send, turn, assignment, entries, text, settings.check)
      // A correction came while the script ran: the model reads it.
      continue(send, turn, assignment, config, entries, settings)
    }
    Error(error) -> without_journal(send, turn, error)
  }
}

fn continue(
  send: Send,
  turn: Turn,
  assignment: Assignment,
  config: agent_loop.TurnConfig,
  entries: List(TurnEntry),
  settings: Settings,
) -> End {
  let ports =
    turn_ports.connect(
      send,
      turn,
      assignment,
      settings.model_pause_ms,
      settings.draining,
      settings.steer_policy,
    )
  let result = agent_loop.run_turn(ports, config, entries)
  case result.end {
    agent_loop.TurnFinished(text) -> {
      use <- bool.guard(settings.draining(), Handoff)
      use <- answer(
        send,
        turn,
        assignment,
        result.entries,
        text,
        settings.check,
      )
      continue(send, turn, assignment, config, result.entries, settings)
    }
    agent_loop.TurnBudgetExhausted(code) -> give_up(send, turn, code)
    agent_loop.TurnRequestLimitReached ->
      give_up(send, turn, "turn_request_limit_reached")
    agent_loop.TurnContextTooLarge -> give_up(send, turn, "context_too_large")
    agent_loop.TurnOutputLimitReached ->
      give_up(send, turn, "output_limit_reached")
    // The provider or the hub failed for a while: the model is still there.
    agent_loop.TurnModelUnavailable -> give_up(send, turn, "model_no_answer")
    agent_loop.TurnModelDenied(code) if code == model.draining -> Handoff
    agent_loop.TurnModelDenied(code) if code == model.hub_unavailable ->
      Unconfirmed
    // Before the model request or its summary. There is nothing to fail.
    agent_loop.TurnModelDenied("turn_stopped") | agent_loop.TurnStopped ->
      Stopped
    agent_loop.TurnModelDenied("claim_lost") -> ClaimLost
    // Every model route cools; the hub wakes the turn at the reset.
    agent_loop.TurnModelDenied("models_cooling") -> Waiting
    agent_loop.TurnModelDenied(code) -> give_up(send, turn, code)
    agent_loop.TurnJournalLost(error) -> without_journal(send, turn, error)
    agent_loop.TurnPaused -> Handoff
    agent_loop.TurnWaitingForHuman -> Waiting
  }
}

fn answer(
  send: Send,
  turn: Turn,
  assignment: Assignment,
  entries: List(TurnEntry),
  text: String,
  check: fn() -> Result(Option(hub_client.Checked), PortError),
  resume: fn() -> End,
) -> End {
  let pending = agent_loop.denied("steering_pending")
  let refused = fn() { give_up(send, turn, "answer_refused") }
  case assignment.answer(entries, text) {
    Error(no_answer) ->
      give_up(send, turn, assignment.no_answer_code(no_answer))
    Ok(answer) ->
      case check() {
        Error(error) -> ended_without(error, fn() { Unconfirmed })
        Ok(checked) ->
          case hub_client.finish(send, turn, answer, check: checked) {
            Ok(Nil) -> Answered
            // A correction arrived between the last poll and the finish.
            Error(error) if error == pending -> resume()
            Error(error) -> ended_without(error, refused)
          }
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
    None -> Unconfirmed
    Some("claim_lost") -> ClaimLost
    Some("turn_stopped") -> Stopped
    Some(_) -> refused()
  }
}
