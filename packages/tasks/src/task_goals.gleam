//// The third public file of the tasks module: how a card runs. A card is
//// classic unless it has a goal; either may have a deferred start. This module
//// keeps the plan, the cycles of the attempts of a goal and what the check
//// command of a turn gave. It decides no verdict and does not authenticate
//// anybody.
////
//// Every write is safe to repeat. Refusals are those of `tasks`.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import tasks
import tasks/goal/sql
import tasks/goal_rules as rules
import tasks/postgres as shared

/// The most cycles that a goal may have, and those it has by default.
pub const most_cycles = rules.most_cycles

pub const default_cycles = 20

/// The characters that gaps and the output of a command are clipped to.
pub const text_limit = rules.text_limit

pub opaque type Store {
  Store(db: pog.Connection)
}

pub fn postgres(db: pog.Connection) -> Store {
  Store(db)
}

/// Who checks the result of a cycle.
pub type Check {
  /// This command, in the sandbox of the turn: exit code 0 passes.
  Command(command: String)
  /// A model call without tools.
  Judge
}

pub type Goal {
  Goal(
    criterion: String,
    check: Check,
    max_cycles: Int,
    budget_micro: Option(Int),
    /// Unix seconds.
    deadline: Option(Int),
  )
}

/// A deferred start: at `at`, unix seconds, as the member `by`.
pub type Start {
  Start(at: Int, by: String)
}

pub type Plan {
  Plan(
    goal: Option(Goal),
    start: Option(Start),
    /// Why a deferred start was refused.
    note: Option(String),
  )
}

pub fn classic() -> Plan {
  Plan(goal: None, start: None, note: None)
}

pub type Due {
  Due(board_id: String, task_id: String, at: Int, by: String)
}

/// One cycle of the attempt `claim_no`, the one whose conversation holds it.
pub type Key {
  Key(task_id: String, claim_no: Int, cycle_no: Int)
}

pub type Verdict {
  Passed
  Failed
  /// The judge answered something else than a verdict.
  Unreadable
  JudgeFailed
  /// The goal has a command and the turn brought no result of it.
  CheckMissing
}

pub type CommandResult {
  CommandResult(exit_code: Int, output: String)
}

pub type Judged {
  Judged(
    turn_id: String,
    verdict: Verdict,
    gaps: String,
    evidence_digest: String,
    command: Option(CommandResult),
    judge_cost_micro: Int,
  )
}

pub type Cycle {
  Cycle(
    key: Key,
    session_id: String,
    /// None until the message of the cycle is known to be sent.
    message_sequence: Option(Int),
    /// None while the cycle is open.
    judged: Option(Judged),
  )
}

pub fn plan(store: Store, task_id: String) -> Result(Plan, tasks.Refusal) {
  use rows <- query(sql.read_plan(store.db, task_id))
  case rows {
    [] -> classic()
    [row, ..] ->
      Plan(
        goal: case row.mode {
          "goal" ->
            Some(Goal(
              criterion: row.criterion,
              check: case row.check_command {
                "" -> Judge
                command -> Command(command)
              },
              max_cycles: row.max_cycles,
              budget_micro: rules.positive(row.budget_micro),
              deadline: rules.positive(row.deadline),
            ))
          _ -> None
        },
        start: rules.positive(row.start_at)
          |> option.map(Start(_, row.start_by)),
        note: rules.present(row.start_note),
      )
  }
}

/// `None` makes the card classic. Only a card that has not started changes.
pub fn set_goal(
  store: Store,
  task_id: String,
  goal: Option(Goal),
) -> Result(Nil, tasks.Refusal) {
  use _ <- result.try(case goal {
    Some(goal) -> check_goal(goal)
    None -> Ok(Nil)
  })
  let written = case goal {
    None -> sql.set_goal(store.db, task_id, "classic", "", "", 20, 0, 0)
    Some(goal) ->
      sql.set_goal(
        store.db,
        task_id,
        "goal",
        goal.criterion,
        case goal.check {
          Command(command) -> command
          Judge -> ""
        },
        goal.max_cycles,
        option.unwrap(goal.budget_micro, 0),
        option.unwrap(goal.deadline, 0),
      )
  }
  changed(written)
}

pub fn check_goal(goal: Goal) -> Result(Nil, tasks.Refusal) {
  let command = case goal.check {
    Command(command) -> Some(command)
    Judge -> None
  }
  rules.check(
    goal.criterion,
    command,
    goal.max_cycles,
    goal.budget_micro,
    goal.deadline,
  )
  |> result.map_error(tasks.Invalid)
}

pub fn schedule(
  store: Store,
  task_id: String,
  at at: Int,
  by by: String,
) -> Result(Nil, tasks.Refusal) {
  use <- bool.guard(at <= 0, Error(tasks.Invalid("start_at")))
  changed(sql.set_start(store.db, task_id, at, by))
}

/// Removes the schedule, if there is one. `note` says why it was refused.
pub fn unschedule(
  store: Store,
  task_id: String,
  note note: String,
) -> Result(Nil, tasks.Refusal) {
  use _ <- query(sql.clear_start(store.db, task_id, note))
  Nil
}

/// The `ready` cards whose start is at or before `now`, at most 100.
pub fn due(store: Store, now now: Int) -> Result(List(Due), tasks.Refusal) {
  use rows <- query(sql.list_due(store.db, now))
  list.map(rows, fn(row) {
    Due(
      board_id: row.board_id,
      task_id: row.task_id,
      at: option.unwrap(row.start_at, 0),
      by: option.unwrap(row.start_by, ""),
    )
  })
}

/// The row of a cycle, written before its message is sent.
pub fn open_cycle(
  store: Store,
  key: Key,
  session_id: String,
) -> Result(Nil, tasks.Refusal) {
  use _ <- query(sql.open_cycle(
    store.db,
    key.task_id,
    key.claim_no,
    key.cycle_no,
    session_id,
  ))
  Nil
}

pub fn sent(
  store: Store,
  key: Key,
  message_sequence: Int,
) -> Result(Nil, tasks.Refusal) {
  use _ <- query(sql.set_message(
    store.db,
    key.task_id,
    key.claim_no,
    key.cycle_no,
    message_sequence,
  ))
  Nil
}

/// The first verdict of a cycle stays.
pub fn judge(
  store: Store,
  key: Key,
  judged: Judged,
) -> Result(Nil, tasks.Refusal) {
  let #(checked, exit_code, output) = case judged.command {
    Some(command) -> #(True, command.exit_code, rules.clip(command.output))
    None -> #(False, 0, "")
  }
  use _ <- query(sql.judge_cycle(
    store.db,
    key.task_id,
    key.claim_no,
    key.cycle_no,
    judged.turn_id,
    verdict_name(judged.verdict),
    rules.clip(judged.gaps),
    judged.evidence_digest,
    checked,
    exit_code,
    output,
    judged.judge_cost_micro,
  ))
  Nil
}

/// The cycles of a card, oldest first.
pub fn cycles(
  store: Store,
  task_id: String,
) -> Result(List(Cycle), tasks.Refusal) {
  use rows <- result.try(query(sql.list_cycles(store.db, task_id), fn(r) { r }))
  list.try_map(rows, fn(row) {
    use judged <- result.map(case row.verdict {
      "" -> Ok(None)
      name -> {
        use verdict <- result.map(verdict_of(name))
        Some(Judged(
          turn_id: row.turn_id,
          verdict:,
          gaps: row.gaps,
          evidence_digest: row.evidence_digest,
          command: case row.checked {
            True -> Some(CommandResult(row.exit_code, row.output))
            False -> None
          },
          judge_cost_micro: row.judge_cost_micro,
        ))
      }
    })
    Cycle(
      key: Key(task_id, row.claim_no, row.cycle_no),
      session_id: row.session_id,
      message_sequence: rules.positive(row.message_sequence),
      judged:,
    )
  })
}

/// The latest cycle that a conversation holds, with its message if sent.
pub fn latest_in(
  store: Store,
  session_id: String,
) -> Result(Option(#(Key, Option(Int))), tasks.Refusal) {
  use rows <- query(sql.session_cycle(store.db, session_id))
  list.first(rows)
  |> option.from_result
  |> option.map(fn(row) {
    #(
      Key(row.task_id, row.claim_no, row.cycle_no),
      rules.positive(row.message_sequence),
    )
  })
}

/// What the check command of this turn gave. The last report wins: the caller
/// has to check that the reporter still holds the turn.
pub fn save_command(
  store: Store,
  turn_id: String,
  command: CommandResult,
) -> Result(Nil, tasks.Refusal) {
  use _ <- query(sql.save_command(
    store.db,
    turn_id,
    command.exit_code,
    rules.clip(command.output),
  ))
  Nil
}

pub fn command_result(
  store: Store,
  turn_id: String,
) -> Result(Option(CommandResult), tasks.Refusal) {
  use rows <- query(sql.read_command(store.db, turn_id))
  list.first(rows)
  |> option.from_result
  |> option.map(fn(row) { CommandResult(row.exit_code, row.output) })
}

pub fn verdict_name(verdict: Verdict) -> String {
  case verdict {
    Passed -> "passed"
    Failed -> "failed"
    Unreadable -> "unreadable"
    JudgeFailed -> "judge_failed"
    CheckMissing -> "check_missing"
  }
}

fn verdict_of(name: String) -> Result(Verdict, tasks.Refusal) {
  case name {
    "passed" -> Ok(Passed)
    "failed" -> Ok(Failed)
    "unreadable" -> Ok(Unreadable)
    "judge_failed" -> Ok(JudgeFailed)
    "check_missing" -> Ok(CheckMissing)
    _ -> Error(tasks.Failed(detail: "unknown verdict " <> name))
  }
}

/// A statement that writes only a card that has not started.
fn changed(
  written: Result(pog.Returned(row), pog.QueryError),
) -> Result(Nil, tasks.Refusal) {
  use rows <- result.try(query(written, fn(rows) { rows }))
  case rows {
    [] -> Error(tasks.NotAllowed)
    [_, ..] -> Ok(Nil)
  }
}

fn query(
  returned: Result(pog.Returned(row), pog.QueryError),
  to: fn(List(row)) -> a,
) -> Result(a, tasks.Refusal) {
  shared.query(returned)
  |> tasks.answered(fn(returned: pog.Returned(row)) { to(returned.rows) })
}
