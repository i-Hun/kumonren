//// The second public file of the mcp_calls module: lists of calls, and plans, whose
//// lines go one at a time. The refusals of `mcp_calls` hold here too.

import gleam/option.{type Option}
import gleam/result
import mcp_calls
import mcp_calls/keep_plan/handler as keep_plan
import mcp_calls/keep_plan/postgres
import mcp_calls/plan
import mcp_calls/plan_check
import mcp_calls/store_error.{type StoreError}
import pog

/// A line of a list of calls. In a plan it may take values from the answers of
/// earlier lines, wait for slow work and say what its own answer must hold.
pub type Line =
  plan.Line

/// Which line of a list is no call.
pub type UnreadableLine =
  plan.UnreadableLine

pub const unreadable_line_to_string = plan.unreadable_line_to_string

/// Reads a list of calls, one on each line that is not blank, each as
/// `mcp_calls.read_call` does.
pub fn read_lines(text: String) -> Result(List(Line), UnreadableLine) {
  plan.read(text)
}

/// Whether the lines depend on each other. Then they go one at a time.
pub fn is_plan(lines: List(Line)) -> Bool {
  plan.is_plan(lines)
}

/// Why a plan cannot be made.
pub type PlanProblem =
  plan_check.PlanProblem

pub const plan_problem_to_string = plan_check.plan_problem_to_string

/// Says whether a plan can be made. `asks` tells which tools ask a person, and
/// `minutes` how long a yes lasts.
pub fn check_plan(
  lines: List(Line),
  asks asks: fn(String) -> Bool,
  minutes minutes: Int,
) -> Result(Nil, PlanProblem) {
  plan_check.check(lines, asks, minutes)
}

/// What a person reads of a line: the call, where its values come from and what
/// it expects.
pub fn show_line(line: Line) -> String {
  plan.show(line)
}

/// Keeps a plan before its first line goes.
pub fn keep_plan(
  database: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  lines lines: List(Line),
) -> Result(Nil, mcp_calls.Refusal) {
  keep_plan.keep(database, turn_id, list_id, lines)
  |> result.map_error(refusal)
}

/// What may be done now with a line, whose `text` is the one of the file.
pub type NextLine {
  /// It belongs to no plan.
  Free
  /// It may go with these arguments, every value in its place. One that waits has
  /// a `look`: how often it went.
  Go(arguments: String, look: Option(Int))
  /// It waits, and its next look comes later.
  Later
  /// It may not go any more.
  Stopped(why: String)
}

/// Decides that. The same line gives the same arguments.
pub fn next_line(
  database: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  number number: Int,
  text text: String,
) -> Result(NextLine, mcp_calls.Refusal) {
  keep_plan.Place(turn_id:, list_id:, number:)
  |> keep_plan.next(database, _, text)
  |> result.map(fn(next) {
    case next {
      keep_plan.Free -> Free
      keep_plan.Go(arguments:, look:) -> Go(arguments:, look:)
      keep_plan.Later -> Later
      keep_plan.Stopped(why:) -> Stopped(why:)
    }
  })
  |> result.map_error(refusal)
}

/// What came of the call of a line.
pub type Answer {
  Answered(text: String)
  /// There is none, and `why` is for a person.
  NoAnswer(why: String)
}

/// What became of a line whose call was made.
pub type EndOfLine {
  /// The next one may go.
  Done
  /// It has to look again, later.
  Again
  /// The answer is not what it expects, and no later line may go.
  NotAsExpected(why: String)
}

/// Ends a line with its answer or the reason why there is none. With a `look` a
/// line that waits may go on waiting.
pub fn finish_line(
  database: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  number number: Int,
  text text: String,
  look look: Option(Int),
  answer answer: Answer,
) -> Result(EndOfLine, mcp_calls.Refusal) {
  let answer = case answer {
    Answered(text:) -> plan.Answered(text:)
    NoAnswer(why:) -> plan.NoAnswer(why:)
  }
  keep_plan.Place(turn_id:, list_id:, number:)
  |> keep_plan.finish(database, _, text, look, answer)
  |> result.map(fn(end) {
    case end {
      keep_plan.Done -> Done
      keep_plan.Again -> Again
      keep_plan.Failed(why:) -> NotAsExpected(why:)
    }
  })
  |> result.map_error(refusal)
}

/// A group's immutable receipt, without recovering the original file.
pub fn list_receipt(
  database: pog.Connection,
  turn_id: String,
  list_id: String,
) -> Result(Option(String), mcp_calls.Refusal) {
  postgres.list_receipt(database, turn_id, list_id) |> result.map_error(refusal)
}

/// The owning list and its original receipt, including on a later look.
pub fn step_receipt(
  database: pog.Connection,
  turn_id: String,
  call_id: String,
) -> Result(Option(#(String, String)), mcp_calls.Refusal) {
  postgres.step_receipt(database, turn_id, call_id) |> result.map_error(refusal)
}

/// When a plan of the turn looks again, in RFC 3339.
pub fn next_look(
  database: pog.Connection,
  turn_id: String,
) -> Result(Option(String), mcp_calls.Refusal) {
  postgres.next_look(database, turn_id) |> result.map_error(refusal)
}

/// How far a plan came, including the tool and its reason for stopping.
pub type PlanEnd =
  postgres.PlanEnd

/// The original sentence saved with a turn and compared during replay.
pub const end_to_string = keep_plan.end_to_string

/// Each plan of these turns with its turn, the oldest first. Keep the facts
/// separate so each surface can present them in its language.
pub fn plan_ends(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(List(#(String, PlanEnd)), mcp_calls.Refusal) {
  postgres.ends(database, turn_ids) |> result.map_error(refusal)
}

fn refusal(error: StoreError) -> mcp_calls.Refusal {
  case error {
    store_error.StoreUnavailable -> mcp_calls.TryAgain
    store_error.StoreDefect(detail:) -> mcp_calls.Broken(detail:)
  }
}
