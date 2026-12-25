//// The second public file of the mcp_calls module: lists of calls, and plans, whose
//// lines go one at a time. The refusals of `mcp_calls` hold here too.

import gleam/option.{type Option}
import gleam/result
import mcp_calls
import mcp_calls/keep_plan/handler as keep_plan
import mcp_calls/keep_plan/postgres
import mcp_calls/plan
import mcp_calls/plan_check
import mcp_calls/ports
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
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  lines lines: List(Line),
) -> Result(Nil, mcp_calls.Refusal) {
  keep_plan.keep(postgres.steps(db), turn_id, list_id, lines)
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
  db: pog.Connection,
  turn_id turn_id: String,
  list_id list_id: String,
  number number: Int,
  text text: String,
) -> Result(NextLine, mcp_calls.Refusal) {
  keep_plan.Place(turn_id:, list_id:, number:)
  |> keep_plan.next(postgres.steps(db), _, text)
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
  db: pog.Connection,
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
  |> keep_plan.finish(postgres.steps(db), _, text, look, answer)
  |> result.map(fn(end) {
    case end {
      keep_plan.Done -> Done
      keep_plan.Again -> Again
      keep_plan.Failed(why:) -> NotAsExpected(why:)
    }
  })
  |> result.map_error(refusal)
}

/// When a plan of the turn looks again, in RFC 3339.
pub fn next_look(
  db: pog.Connection,
  turn_id: String,
) -> Result(Option(String), mcp_calls.Refusal) {
  postgres.next_look(db, turn_id) |> result.map_error(refusal)
}

/// How the plans of a turn ended: the id of the list and a sentence for the person.
pub fn plan_ends(
  db: pog.Connection,
  turn_id: String,
) -> Result(List(#(String, String)), mcp_calls.Refusal) {
  keep_plan.ends(postgres.steps(db), turn_id) |> result.map_error(refusal)
}

fn refusal(error: ports.StoreError) -> mcp_calls.Refusal {
  case error {
    ports.StoreUnavailable -> mcp_calls.TryAgain
    ports.StoreDefect(detail:) -> mcp_calls.Broken(detail:)
  }
}
