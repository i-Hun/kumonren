//// One step of a goal: wait for the turn of the current cycle, check its
//// result, then finish the card, block it or send the next cycle.
////
//// No progress, written down in advance: a command gives the same
//// exit code and output in 3 cycles in a row; without a command the result of
//// the executor and its actions are the same as those of the cycle before.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/answer_note
import hub/card_model
import hub/message_intake
import hub/task_delivery
import hub/team_board/attempt_end
import hub/team_board/containment
import hub/team_board/cycles
import hub/team_board/declared
import hub/team_board/goal_verdict.{type Run, Run} as verdict
import hub/team_board/review
import hub/team_board/review_notice
import hub/team_board/settle
import hub/team_board/shared.{type Problem}
import sessions
import task_goals.{type Cycle, type Judged}
import task_threads
import tasks

/// Advance the current cycle using the messages and verdicts already stored.
pub fn step(run: Run) -> Result(Nil, Problem) {
  use entries <- result.try(shared.entries(run.board.context, run.session_id))
  case list.reverse(run.cycles) {
    [] -> adopt(run, entries)
    [current, ..before] ->
      case current.message_sequence, current.key.cycle_no, before {
        None, 1, _ -> adopt(run, entries)
        None, number, [previous, ..] ->
          case previous.judged {
            Some(judged) -> send(run, number, judged, None)
            None -> Ok(Nil)
          }
        None, _, [] -> Ok(Nil)
        Some(_), _, _ -> follow(run, entries, current, before)
      }
  }
}

/// The first cycle is the turn that the start of the card opened.
fn adopt(run: Run, entries: List(sessions.Entry)) -> Result(Nil, Problem) {
  case shared.opening(entries) {
    Some(first) if first.correction == Some(sessions.Cancelled) -> cancelled(run)
    Some(first) -> {
      let goals = shared.goals(run.board.context)
      let key = task_goals.Key(run.task.task_id, run.origin, 1)
      use _ <- result.try(
        task_goals.open_cycle(goals, key, run.session_id) |> shared.refusable,
      )
      task_goals.sent(goals, key, first.sequence, replaces: None)
      |> shared.refusable
    }
    None -> overdue(run, None)
  }
}

fn follow(
  run: Run,
  entries: List(sessions.Entry),
  current: Cycle,
  before: List(Cycle),
) -> Result(Nil, Problem) {
  case shared.cycle_turn(entries, current) {
    None -> unanswered(run, entries, current, before)
    Some(turn) ->
      case turn.state {
        sessions.Running | sessions.Waiting -> overdue(run, Some(turn))
        // `settle` blocks a failed turn and releases a stopped one.
        sessions.Stopping | sessions.Stopped | sessions.Failed(..) -> Ok(Nil)
        sessions.Done(answer:, ..) -> {
          use declared <- result.try(declared.block(
            run.board,
            run.task.task_id,
            turn.turn_id,
          ))
          // The agent gave up: `settle` blocks the card, nothing is judged.
          use <- bool.guard(declared != None, Ok(Nil))
          // A worker may have missed both decisions. Do not even dispatch
          // a judge for a stopped attempt. Intake checks again before sending.
          use stopped <- result.try(containment.stopped(run))
          use <- bool.lazy_guard(stopped, fn() { quarantined(run) })
          case current.judged {
            Some(judged) -> act(run, current, before, judged, answer)
            None -> check(run, current, before, turn.turn_id, answer)
          }
        }
      }
  }
}

fn quarantined(run: Run) -> Result(Nil, Problem) {
  block(run, tasks.NoAccess, "goal: the agent is quarantined")
}

fn cancelled(run: Run) -> Result(Nil, Problem) {
  block(run, tasks.NeedsInput, "goal: the cycle message was cancelled")
}

/// A correction that a turn of the starter took in needs another send when the
/// conversation falls quiet. A cancelled message must not be sent again.
fn unanswered(
  run: Run,
  entries: List(sessions.Entry),
  current: Cycle,
  before: List(Cycle),
) -> Result(Nil, Problem) {
  let found =
    list.find(entries, fn(entry) {
      Some(entry.sequence) == current.message_sequence
    })
  case found {
    Error(Nil) -> overdue(run, None)
    Ok(mine) if mine.correction == Some(sessions.Cancelled) -> cancelled(run)
    Ok(mine) if mine.waiting -> overdue(run, None)
    Ok(mine) -> {
      let again =
        list.filter(entries, fn(entry) {
          entry.sequence > mine.sequence && entry.text == mine.text
        })
        |> list.last
      case again, before {
        // Sent again by a hub that did not live to write it down.
        Ok(later), _ if later.correction == Some(sessions.Cancelled) ->
          cancelled(run)
        Ok(later), _ ->
          task_goals.sent(
            shared.goals(run.board.context),
            current.key,
            later.sequence,
            replaces: Some(mine.sequence),
          )
          |> shared.refusable
        Error(Nil), [previous, ..] ->
          case shared.talking(entries), previous.judged {
            False, Some(judged) ->
              send(run, current.key.cycle_no, judged, Some(mine.sequence))
            True, _ | False, None -> overdue(run, None)
          }
        Error(Nil), [] -> overdue(run, None)
      }
    }
  }
}

/// A turn that works past the deadline or the budget is stopped. It is stopped
/// first: after the death of a hub in between, `settle` blocks the card, but
/// nothing would stop the turn of a blocked one.
fn overdue(run: Run, turn: Option(sessions.Turn)) -> Result(Nil, Problem) {
  use reason <- result.try(limit_reached(run))
  case reason {
    None -> Ok(Nil)
    Some(reason) -> {
      use _ <- result.try(case turn {
        Some(turn) -> shared.stop_turn(run.board.context, run.session_id, turn)
        None -> Ok(Nil)
      })
      block_noticed(run, tasks.NeedsInput, reason, review_notice.of(reason))
    }
  }
}

fn check(
  run: Run,
  current: Cycle,
  before: List(Cycle),
  turn_id: String,
  answer: String,
) -> Result(Nil, Problem) {
  let goals = shared.goals(run.board.context)
  use judged <- result.try(case run.goal.check {
    task_goals.Command(_) -> {
      use found <- result.map(
        task_goals.command_result(goals, turn_id) |> shared.refusable,
      )
      Some(verdict.by_command(turn_id, found))
    }
    task_goals.Judge -> {
      let original = answer_note.original(answer)
      verdict.by_result(run, turn_id, original, before)
    }
  })
  case judged {
    // Nothing is known yet: the next pass asks again.
    None -> overdue(run, None)
    Some(judged) -> {
      use _ <- result.try(
        task_goals.judge(goals, current.key, judged) |> shared.refusable,
      )
      // The first verdict of a cycle stays, also that of another hub.
      use stored <- result.try(
        task_goals.cycles(goals, run.task.task_id) |> shared.refusable,
      )
      let stored =
        list.filter(stored, fn(cycle) { cycle.key.claim_no == run.origin })
      case list.reverse(stored) {
        [latest, ..before] ->
          case latest.key == current.key, latest.judged {
            True, Some(judged) ->
              act(Run(..run, cycles: stored), latest, before, judged, answer)
            _, _ -> Ok(Nil)
          }
        [] -> Ok(Nil)
      }
    }
  }
}

fn act(
  run: Run,
  current: Cycle,
  before: List(Cycle),
  judged: Judged,
  answer: String,
) -> Result(Nil, Problem) {
  case judged.verdict {
    task_goals.Passed -> {
      let thread =
        task_threads.Run(
          shared.id(run.board),
          run.task.task_id,
          run.origin,
          run.session_id,
          judged.turn_id,
          run.person,
        )
      settle.finish(run.board, run.task, run.attempt, thread, answer)
    }
    task_goals.Unreadable ->
      block(run, tasks.Transient, "goal: unreadable judge: " <> judged.gaps)
    task_goals.JudgeFailed ->
      block(run, tasks.Transient, "goal: the judge failed: " <> judged.gaps)
    task_goals.CheckMissing ->
      block(run, tasks.Transient, "goal: " <> judged.gaps)
    task_goals.Failed -> {
      let number = current.key.cycle_no
      let limit = number >= run.goal.max_cycles
      use <- bool.lazy_guard(limit, fn() {
        let note =
          "goal: the limit of "
          <> int.to_string(run.goal.max_cycles)
          <> " cycles is reached: "
          <> judged.gaps
        block(run, tasks.NeedsInput, note)
      })
      use <- bool.lazy_guard(cycles.no_progress(run.goal, before, judged), fn() {
        block(run, tasks.NeedsInput, "goal: no progress: " <> judged.gaps)
      })
      send(run, number + 1, judged, None)
    }
  }
}

fn block(
  run: Run,
  reason: tasks.BlockReason,
  note: String,
) -> Result(Nil, Problem) {
  block_noticed(run, reason, note, None)
}

fn block_noticed(
  run: Run,
  reason: tasks.BlockReason,
  note: String,
  notice: Option(tasks.SystemNotice),
) -> Result(Nil, Problem) {
  attempt_end.end_attempt(run.board, run.task, run.attempt, fn(claim_no) {
    tasks.block_noticed(
      run.board.store,
      shared.id(run.board),
      run.task.task_id,
      claim_no,
      reason,
      settle.clip(note, 2000),
      notice,
    )
  })
  |> result.replace(Nil)
}

fn limit_reached(run: Run) -> Result(Option(String), Problem) {
  use reason <- result.try(review.running_limit(run.board, run.task))
  use <- bool.guard(reason != None, Ok(reason))
  cycles.limit_reached(run.board.context, run.goal, run.cycles)
}

/// The message of a cycle goes into the conversation of the attempt. Its request
/// key comes from the attempt, the cycle and the message that it replaces, so a
/// repeat sends nothing again. The limits are looked at first: a hub that cannot
/// send must not wait past them.
fn send(
  run: Run,
  number: Int,
  judged: Judged,
  replaces: Option(Int),
) -> Result(Nil, Problem) {
  let context = run.board.context
  let goals = shared.goals(context)
  let task_id = run.task.task_id
  let board_id = shared.id(run.board)
  let key = task_goals.Key(task_id, run.origin, number)
  use reason <- result.try(limit_reached(run))
  use <- bool.lazy_guard(reason != None, fn() {
    let reason = option.unwrap(reason, "")
    block_noticed(run, tasks.NeedsInput, reason, review_notice.of(reason))
  })
  case access.may_start_work(context, run.session_id) {
    Error(access.Unknown) -> Ok(Nil)
    Error(access.NotActive) ->
      block(
        run,
        tasks.NeedsInput,
        "goal: the member who started it may not work here any more",
      )
    Error(access.KeyEnded) ->
      block(run, tasks.NeedsInput, "goal: the key of its program has ended")
    Ok(_) -> {
      let text = verdict.message(run, number, judged)
      // Read now: the starter may have written while the judge was asked.
      use entries <- result.try(shared.entries(context, run.session_id))
      // Our own message of this cycle, sent before a crash, has an active turn.
      let ours =
        replaces == None
        && list.any(entries, fn(entry) {
          entry.correction != Some(sessions.Cancelled) && entry.text == text
        })
      use <- bool.guard(shared.talking(entries) && !ours, Ok(Nil))
      let choice = card_model.require(context, run.attempt.model)
      use <- bool.lazy_guard(result.is_error(choice), fn() {
        let note = card_model.note(run.attempt.model)
        let notice = Some(card_model.notice(run.attempt.model))
        block_noticed(run, tasks.NeedsInput, "goal: " <> note, notice)
      })
      use _ <- result.try(
        task_goals.open_cycle(goals, key, run.session_id) |> shared.refusable,
      )
      let prefix = run.name <> "-" <> int.to_string(number)
      let request = case replaces {
        None -> prefix
        Some(sequence) -> prefix <> "-" <> int.to_string(sequence)
      }
      let accepted =
        context.accept_with_choice(
          run.session_id,
          request,
          text,
          sessions.per_turn_sandbox,
          message_intake.Task(
            message_intake.Board(task_id, run.origin, run.person),
            run.attempt.model,
            request,
            fn(tx, session, sequence) {
              task_delivery.sent(
                tx,
                board_id,
                key,
                run.person,
                session,
                sequence,
                replaces,
              )
            },
          ),
        )
      use <- bool.lazy_guard(accepted == Error(sessions.AgentQuarantined), fn() {
        quarantined(run)
      })
      use receipt <- result.try(result.map_error(accepted, shared.Turn))
      // A Stop or a cancel may have won: then no cycle starts.
      use now <- result.try(shared.get(run.board, task_id))
      let same = now.claim_no == run.attempt.claim_no
      use <- bool.guard(same && now.status == tasks.Running, Ok(Nil))
      // The engine can reclaim this cycle before the send returns.
      use continued <- result.try(
        task_delivery.continued(
          context.database,
          board_id,
          key,
          run.session_id,
          run.person,
          receipt.sequence,
        )
        |> shared.refusable,
      )
      use <- bool.guard(continued, Ok(Nil))
      shared.stop(run.board, run.person, run.origin, task_id)
    }
  }
}
