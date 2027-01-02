//// What one attempt of a goal is, the verdict on the result of a cycle and the message that the verdict asks for.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/task_evidence as evidence
import hub/team_board/attempt_end
import hub/team_board/card_limit
import hub/team_board/cycles
import hub/team_board/declared
import hub/team_board/judge
import hub/team_board/judge_actions
import hub/team_board/review_notice
import hub/team_board/review_policy
import hub/team_board/settle
import hub/team_board/shared.{type Board, type Problem}
import storage
import task_acceptance
import task_assignments
import task_goals.{type Cycle, type Goal, type Judged}
import task_threads
import tasks
import wisp

/// The attempt that owns this conversation and all its cycles.
pub type Run {
  Run(
    board: Board,
    task: tasks.Task,
    goal: Goal,
    attempt: task_assignments.Attempted,
    person: String,
    origin: Int,
    name: String,
    session_id: String,
    /// Of this attempt, oldest first.
    cycles: List(Cycle),
  )
}

/// Don't judge or retry a declared block, or a personal card's legacy block answer.
pub fn unless_blocked(
  run: Run,
  turn_id: String,
  answer: String,
  otherwise: fn() -> Result(Nil, Problem),
) -> Result(Nil, Problem) {
  use reported <- result.try(declared.block(
    run.board,
    run.task.task_id,
    turn_id,
  ))
  // The declared reason takes precedence. `settle` closes that attempt.
  use <- bool.guard(reported != None, Ok(Nil))
  use <- bool.lazy_guard(run.board.owner == None, otherwise)
  case declared.fallback(answer) {
    None -> otherwise()
    Some(#(note, notice)) -> end_blocked(run, tasks.NeedsInput, note, notice)
  }
}

/// Only a reported zero exit code passes.
pub fn by_command(
  turn_id: String,
  found: Option(task_goals.CommandResult),
) -> Judged {
  let judged = fn(verdict, gaps, digest) {
    task_goals.Judged(
      turn_id:,
      verdict:,
      gaps:,
      evidence_digest: digest,
      command: found,
      judge_cost_micro: 0,
    )
  }
  case found {
    None ->
      judged(
        task_goals.CheckMissing,
        "the turn brought no result of the check command",
        "",
      )
    Some(command) -> {
      let code = int.to_string(command.exit_code)
      let digest = shared.digest([code, command.output])
      case command.exit_code {
        0 -> judged(task_goals.Passed, "", digest)
        _ ->
          judged(
            task_goals.Failed,
            "the check command exited with code " <> code,
            digest,
          )
      }
    }
  }
}

/// The same result after the same actions of its turn is not judged twice. The
/// judge also reads the actions of the earlier cycles, `before`, newest first.
/// No verdict yet if actions cannot be read, a limit intervened or the judge
/// needs another pass.
pub fn by_result(
  run: Run,
  turn_id: String,
  answer: String,
  before: List(Cycle),
) -> Result(Option(Judged), Problem) {
  let database = run.board.context.database
  // Before the actions are read: this is asked at every pass.
  use sleeps <- result.try(judge.sleeps(run.board.context, turn_id))
  use <- bool.guard(sleeps, Ok(None))
  let previous =
    list.first(before)
    |> option.from_result
    |> option.then(fn(cycle) { cycle.judged })
  let earlier =
    list.reverse(before)
    |> list.filter_map(fn(cycle) {
      option.to_result(cycle.judged, Nil)
      |> result.map(fn(judged) { judged.turn_id })
    })
  let actions = {
    use judged <- result.try(judge_actions.read(database, turn_id))
    use earlier <- result.map(judge_actions.read_all(database, earlier))
    #(earlier, judged)
  }
  case actions {
    Error(refusal) -> {
      wisp.log_warning("goal judge actions: " <> string.inspect(refusal))
      Ok(None)
    }
    Ok(#(earlier, judged)) -> {
      let digest = judge_actions.evidence_digest(answer, judged)
      case previous {
        Some(last) if last.evidence_digest == digest ->
          Ok(Some(task_goals.Judged(..last, turn_id:, judge_cost_micro: 0)))
        Some(_) | None -> {
          let actions = judge_actions.render(earlier, judged)
          by_judge(run, turn_id, answer, actions, digest)
        }
      }
    }
  }
}

fn by_judge(
  run: Run,
  turn_id: String,
  answer: String,
  actions: String,
  digest: String,
) -> Result(Option(Judged), Problem) {
  use reason <- result.try(cycles.limit_reached(
    run.board.context,
    run.goal,
    run.cycles,
  ))
  use <- bool.guard(reason != None, Ok(None))
  let go_on = fn() {
    shared.get(run.board, run.task.task_id)
    |> result.map(fn(task) { task.status == tasks.Running })
    == Ok(True)
  }
  use found <- result.map(judge.ask(
    run.board,
    run.session_id,
    turn_id,
    run.goal.criterion,
    answer,
    actions,
    go_on,
  ))
  use judgement <- option.map(found)
  let #(verdict, gaps) = case judgement.ruling {
    judge.Met -> #(task_goals.Passed, "")
    judge.NotMet(gaps) -> #(task_goals.Failed, gaps)
    judge.Unreadable -> #(
      task_goals.Unreadable,
      "the answer of the judge is not a verdict",
    )
    // A turn that has no room for its judge never has any.
    judge.Refused("turn_limit_reached")
    | judge.Refused("turn_request_limit_reached") -> #(
      task_goals.JudgeFailed,
      out_of_money,
    )
    judge.Refused(reason) -> #(task_goals.JudgeFailed, reason)
  }
  task_goals.Judged(
    turn_id:,
    verdict:,
    gaps:,
    evidence_digest: digest,
    command: None,
    judge_cost_micro: judgement.cost_micro,
  )
}

const out_of_money = "review: budget exhausted"

/// The verdict on a finished result that a limit of the card left without a
/// check, in the words of a review that ends so. None when the limit is another
/// reason to stop.
pub fn unchecked(turn_id: String, limit: String) -> Option(Judged) {
  let gaps = case limit {
    "goal: the deadline has passed" -> "review: deadline reached"
    "goal: the budget of the card is used up" -> out_of_money
    _ -> limit
  }
  use <- bool.guard(!review_notice.unjudged(gaps), None)
  Some(task_goals.Judged(
    turn_id:,
    verdict: task_goals.JudgeFailed,
    gaps:,
    evidence_digest: "",
    command: None,
    judge_cost_micro: 0,
  ))
}

/// Ends the attempt with this result.
pub fn submit(
  run: Run,
  task: tasks.Task,
  judged: Judged,
  answer: String,
) -> Result(Nil, Problem) {
  let thread =
    task_threads.Run(
      shared.id(run.board),
      run.task.task_id,
      run.origin,
      run.session_id,
      judged.turn_id,
      run.person,
    )
  settle.finish(run.board, task, run.attempt, thread, answer)
}

/// A reviewer cannot stand in for the missing goal judge.
pub fn hand_over(
  run: Run,
  judged: Judged,
  answer: String,
) -> Result(Nil, Problem) {
  let task_id = run.task.task_id
  use <- bool.lazy_guard(run.task.agent_review, fn() {
    // Publish the result and stop the review together, before any reviewer
    // can claim it. Submission still checks the worker's evidence.
    use tx <- storage.transaction(run.board.context.database, fn(error) {
      shared.Refused(tasks.failure(error))
    })
    let board = card_limit.within(run.board, tx)
    use _ <- result.try(submit(Run(..run, board:), run.task, judged, answer))
    use task <- result.try(shared.get(board, task_id))
    use <- bool.guard(
      task.status != tasks.Review || !task.agent_review,
      Ok(Nil),
    )
    // A recovered lease keeps the origin. A replay must not stop a later run.
    use attempts <- result.try(shared.attempts(board, task_id))
    use <- bool.guard(
      shared.latest_run(attempts) != Some(#(run.person, run.origin)),
      Ok(Nil),
    )
    use review <- result.try(review_policy.state(board, task))
    task_assignments.stop_review(
      tx,
      shared.id(board),
      task,
      review,
      judged.gaps,
      to_person: True,
    )
    |> shared.refusable
  })
  use _ <- result.try(
    task_acceptance.require_person(
      run.board.context.database,
      shared.id(run.board),
      task_id,
    )
    |> shared.refusable,
  )
  use task <- result.try(shared.get(run.board, task_id))
  submit(run, task, judged, answer)
}

/// What the next cycle needs to correct.
pub fn message(run: Run, number: Int, judged: Judged) -> String {
  let goal = run.goal
  let instruction = case
    evidence.required_for(run.task.body, run.task.agent_review)
  {
    True -> "\n\n" <> evidence.instruction
    False -> ""
  }
  let gaps = "Gaps:\n" <> judged.gaps
  let evidence = case goal.check {
    task_goals.Judge -> gaps
    task_goals.Command(command) ->
      case judged.command {
        None -> gaps
        Some(found) ->
          "The check command `"
          <> command
          <> "` exited with code "
          <> int.to_string(found.exit_code)
          <> ". Its output:\n"
          <> found.output
      }
  }
  settle.clip(
    history.goal_notice_opening
      <> " This is cycle "
      <> int.to_string(number)
      <> " of at most "
      <> int.to_string(goal.max_cycles)
      <> ". Continue the work and close the gaps.\n\nCriterion:\n"
      <> goal.criterion
      <> instruction
      <> "\n\n"
      <> evidence,
    32_000,
  )
}

/// Ends the attempt of the goal and blocks its card.
pub fn block(
  run: Run,
  reason: tasks.BlockReason,
  note: String,
) -> Result(Nil, Problem) {
  block_noticed(run, reason, note, None)
}

pub fn block_noticed(
  run: Run,
  reason: tasks.BlockReason,
  note: String,
  notice: Option(tasks.SystemNotice),
) -> Result(Nil, Problem) {
  end_blocked(run, reason, settle.clip(note, 2000), notice)
}

fn end_blocked(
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
      note,
      notice,
    )
  })
  |> result.replace(Nil)
}

pub fn quarantined(run: Run) -> Result(Nil, Problem) {
  block(run, tasks.NoAccess, "goal: the agent is quarantined")
}
