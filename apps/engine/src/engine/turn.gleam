//// One claimed turn, from its first step or the one where another engine left
//// it, to `finish`, `fail` or `stopped`.

import agent_loop.{type PortError, type TurnEntry}
import engine/assignment.{type Assignment}
import engine/commands
import engine/comparison
import engine/hub_client.{type Send, type Turn}
import engine/journal
import engine/launcher.{type Launcher}
import engine/model
import engine/personal
import engine/project_context
import engine/renewal
import engine/sandbox
import engine/script
import engine/sending
import gleam/bool
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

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
    check: fn() -> Option(hub_client.Checked),
    /// Runs the script of a trigger, before a new turn begins.
    script: fn() -> script.Scripted,
    /// What the working directory adds to a new message.
    context: fn() -> Option(String),
  )
}

/// The hub holds the limit of a turn; this one only ends a loop without it.
const request_limit = 100

/// How often a running batch of calls is looked at.
const poll_ms = 1000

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
  stops stops: Option(process.Name(Nil)),
) -> End {
  let connect = launcher.http(_, turn.id, turn.token)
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
      check: fn() { None },
      script: fn() { script.without_sandbox(turn) },
      context: fn() { None },
    )
  let nothing_runs = fn() { Ok(Nil) }
  case turn.reports, turn.sandbox {
    [report_a, report_b], _ -> {
      use tool_send <- conduct(send, turn, stops, nothing_runs)
      let task = agent_loop.task(report_a:, report_b:)
      let assignment = comparison.assignment(tool_send, turn, task)
      work(send, turn, assignment, settings)
    }
    [], Some(sandbox) -> {
      let launcher = connect(sandbox)
      // Another engine may have left a command running. Until the journal tells,
      // one counts as open.
      let door = commands.start(open: 1)
      let end = {
        use tool_send <- conduct(send, turn, stops, fn() {
          sandbox.silence(launcher, door, stop_limit_ms)
        })
        let check = fn() { script.check(turn, launcher, door) }
        let script = fn() { script.run(turn, launcher, door) }
        let context = fn() { project_context.read(turn, launcher, door) }
        work(
          send,
          turn,
          personal.assignment(tool_send, turn, launcher, door),
          Settings(..settings, check:, script:, context:),
        )
      }
      commands.end(door)
      end
    }
    [], None -> {
      use tool_send <- conduct(send, turn, stops, nothing_runs)
      let context = fn() { project_context.without_sandbox(turn) }
      let settings = Settings(..settings, context:)
      work(send, turn, personal.without_sandbox(tool_send, turn), settings)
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
  // The hub plans the context and sets the output limit of its route, so the
  // estimate of the loop has nothing to say here.
  let config =
    agent_loop.turn_config(
      tools: assignment.tools,
      request_limit:,
      context_window: 0,
      max_output_tokens: 0,
    )
  case opened(send, turn, assignment, config, settings) {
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

/// The journal of the turn. A new turn gets its first messages, and runs its
/// script before them. With them comes the answer of a script that leaves the
/// model nothing to do.
fn opened(
  send: Send,
  turn: Turn,
  assignment: Assignment,
  config: agent_loop.TurnConfig,
  settings: Settings,
) -> Result(#(List(TurnEntry), Option(String)), PortError) {
  use entries <- result.try(journal.read(send, turn))
  assignment.journal_read(entries)
  case entries {
    [] -> {
      let #(more, answer) = case settings.script() {
        script.NoScript -> #([], None)
        script.Nothing(answer:) -> #([], Some(answer))
        script.Something(note:) -> #([agent_loop.user_message(note)], None)
      }
      let context = project_context.messages(settings.context, answer)
      let opening =
        list.flatten([assignment.opening, context, more])
        |> list.map(agent_loop.said)
      journal.record(send, turn, 0, opening, journal.Opening(config), [])
      |> result.replace(#(opening, answer))
    }
    [_, ..] -> Ok(#(entries, None))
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
  let pending = process.new_subject()
  let execute =
    agent_loop.execute_in_processes(assignment.execute, fn() { False }, poll_ms)
  let reported = fn(reports) {
    process.send(pending, journal.Reports(reports))
    reports
  }
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) {
        let answer =
          model.complete(
            send,
            turn,
            request,
            settings.model_pause_ms,
            settings.draining,
          )
        use reply <- result.map(answer)
        let replay =
          journal.Completion(
            request.number,
            request.max_output_tokens,
            reply.finish,
          )
        process.send(pending, replay)
        reply
      },
      record: fn(position, entries, corrections) {
        let replay = case process.receive(pending, within: 0) {
          Ok(replay) -> replay
          Error(Nil) -> journal.Record
        }
        journal.record(send, turn, position, entries, replay, corrections)
      },
      execute: fn(calls) { reported(execute(calls)) },
      // A stop needs no port: the hub refuses the next request of the loop,
      // and a renewal interrupts the loop with its running calls.
      control: fn() {
        case settings.draining() {
          True -> agent_loop.pause_turn()
          False -> agent_loop.continue_turn()
        }
      },
      steering: fn() { journal.steering(send, turn) },
      steer_policy: settings.steer_policy,
    )
    |> agent_loop.with_keyed_resume(
      option.map(assignment.resume_keyed, fn(resume) {
        fn(call, started) { reported(resume(call, started)) }
      }),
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
  check: fn() -> Option(hub_client.Checked),
  resume: fn() -> End,
) -> End {
  let pending = agent_loop.denied("steering_pending")
  case assignment.answer(entries, text) {
    Error(no_answer) ->
      give_up(send, turn, assignment.no_answer_code(no_answer))
    Ok(answer) ->
      case hub_client.finish(send, turn, answer, check: check()) {
        Ok(Nil) -> Answered
        // A correction arrived between the last poll and the finish.
        Error(error) if error == pending -> resume()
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
    None -> Unconfirmed
    Some("claim_lost") -> ClaimLost
    Some("turn_stopped") -> Stopped
    Some(_) -> refused()
  }
}
