//// The tool `split_task` (ADR-0080): the lead splits its work into tasks of the
//// board of its team, each the turn of an executor in a conversation of its
//// own, and waits for them without an engine. A repeat of the call goes on where
//// the last one stopped.

import audit
import delegation.{type Split, type Work}
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/reply
import hub/send_reply
import hub/split_guard
import hub/split_parts
import hub/split_rights
import hub/team_board/shared.{type Board}
import hub/team_board/start
import skill_hub
import storage
import task_assignments
import tasks
import wisp.{type Response}

pub const tool = "split_task"

const shape_text =
  "not split: the arguments must be {\"parts\": [{\"title\": string, \"instructions\": string, \"agent\": string}], \"wait_minutes\": integer}"

/// Why the call did not go on.
type Stop {
  /// The model reads why nothing was split.
  Said(text: String)
  /// Nobody knows now, or a step failed: the same call may come again.
  Later(detail: String)
}

pub fn run(context: Context, call: Call) -> Response {
  case go(context, call) {
    Ok(response) -> response
    Error(Said(text)) -> send_reply.done("not split: " <> text)
    Error(Later(detail)) -> {
      wisp.log_warning("split_task: " <> detail)
      reply.problem("try_again", 503)
    }
  }
}

fn go(context: Context, call: Call) -> Result(Response, Stop) {
  case json.parse(call.arguments, arguments()) {
    Error(_) -> Ok(send_reply.done(shape_text))
    Ok(#(works, wait_minutes)) -> {
      use _ <- result.try(
        delegation.check(works, wait_minutes) |> result.map_error(refused),
      )
      let digest = delegation.digest(works, wait_minutes)
      let turn_id = call.grant.turn_id
      use found <- result.try(
        delegation.find(context.db, turn_id) |> result.map_error(failed),
      )
      use split <- result.try(case found {
        Some(split) if split.digest == digest -> Ok(split)
        Some(_) -> Error(refused(delegation.OtherSplit))
        None -> create(context, call, works, wait_minutes, digest)
      })
      follow(context, split, works)
    }
  }
}

fn arguments() -> decode.Decoder(#(List(Work), Int)) {
  let part = {
    use title <- decode.field("title", decode.string)
    use instructions <- decode.field("instructions", decode.string)
    use agent <- decode.field("agent", decode.string)
    decode.success(delegation.Work(title:, instructions:, agent:))
  }
  use parts <- decode.field("parts", decode.list(part))
  use wait_minutes <- decode.field("wait_minutes", decode.int)
  decode.success(#(parts, wait_minutes))
}

/// Checks the rights of every part before anything is started.
fn create(
  context: Context,
  call: Call,
  works: List(Work),
  wait_minutes: Int,
  digest: String,
) -> Result(Split, Stop) {
  let session_id = call.grant.session_id
  use scope <- result.try(
    access.team(context, session_id)
    |> result.replace_error(Later("the team is not known")),
  )
  use team <- result.try(case scope {
    Some("team/" <> team) -> Ok(team)
    Some(_) | None -> Error(Said("only work for a team can be split"))
  })
  use person <- result.try(
    access.owner_of(context, session_id)
    |> result.replace_error(Later("the person is not known")),
  )
  use _ <- result.try(
    list.try_each(works, fn(work) {
      split_rights.check(context, call.grant, work)
      |> result.map_error(fn(stop) {
        case stop {
          split_rights.Refused(why) ->
            Said("part \"" <> work.title <> "\": " <> why)
          split_rights.Unknown -> Later("the agent of a part is not known")
        }
      })
    }),
  )
  let board = shared.new(context, team, audit.Engine)
  use parts <- result.try(
    list.index_map(works, fn(work, position) { #(work, position) })
    |> list.try_map(fn(entry) {
      let #(work, position) = entry
      let task_id = delegation.task_id(call.grant.turn_id, position)
      let name = shared.conversation_name(1, task_id)
      use session_id <- result.map(
        start.conversation(board, person, name)
        |> result.map_error(fn(refusal) { Later(string.inspect(refusal)) }),
      )
      delegation.Part(position:, task_id:, session_id:, title: work.title)
    }),
  )
  delegation.add(
    context.db,
    delegation.New(
      lead_turn_id: call.grant.turn_id,
      lead_session_id: call.grant.session_id,
      person:,
      team:,
      digest:,
      lead_agent: option.unwrap(call.grant.written_agent, ""),
      wait_seconds: wait_minutes * 60,
    ),
    parts,
  )
  |> result.map_error(refused)
}

/// Starts what is not started yet, and gives the results when there is nothing
/// left to wait for.
fn follow(
  context: Context,
  split: Split,
  works: List(Work),
) -> Result(Response, Stop) {
  let over = split.closed || split.expired
  use _ <- result.try(case over {
    True -> Ok(Nil)
    False ->
      list.zip(split.parts, works)
      |> list.try_each(fn(entry) { begin(context, split, entry.0, entry.1) })
  })
  use found <- result.try(found(context, split))
  case over || split_parts.all_ended(found) {
    True -> deliver(context, split, found)
    False -> Ok(reply.ok([#("state", json.string("waiting"))], 200))
  }
}

fn found(
  context: Context,
  split: Split,
) -> Result(List(split_parts.Found), Stop) {
  split_parts.found(context, split)
  |> result.replace_error(Later("the parts are not known"))
}

fn deliver(
  context: Context,
  split: Split,
  seen: List(split_parts.Found),
) -> Result(Response, Stop) {
  use _ <- result.try(
    split_parts.stop(context, seen)
    |> result.replace_error(Later("an executor was not stopped")),
  )
  use now <- result.try(found(context, split))
  let text = split_parts.report(split, now)
  use _ <- result.map(
    delegation.close(context.db, split.lead_turn_id)
    |> result.map_error(failed),
  )
  send_reply.done(text)
}

/// Makes the task of a part and sends its message, once. A part that has ended
/// is never started again.
fn begin(
  context: Context,
  split: Split,
  part: delegation.Part,
  work: Work,
) -> Result(Nil, Stop) {
  let board = shared.new(context, split.team, audit.Engine)
  use task <- result.try(task(board, split, part, work))
  use turn <- result.try(
    split_guard.first_turn(context, part.session_id)
    |> result.replace_error(Later("the conversation of a part is not known")),
  )
  let unstarted = task.claim_no == 0 && task.status != tasks.Cancelled
  let unsent = task.claim_no == 1 && task.status == tasks.Running
  use <- bool.guard(turn != None || { !unstarted && !unsent }, Ok(Nil))
  use _ <- result.try(choose_agent(context, split, part, work.agent))
  start.run(board, split.person, task, 0)
  |> result.replace(Nil)
  |> result.map_error(problem)
}

fn task(
  board: Board,
  split: Split,
  part: delegation.Part,
  work: Work,
) -> Result(tasks.Task, Stop) {
  case shared.get(board, part.task_id) {
    Ok(task) -> Ok(task)
    Error(other) -> {
      let unknown = other == shared.Refused(tasks.UnknownTask)
      use <- bool.guard(!unknown, Error(problem(other)))
      let body =
        "This is part "
        <> int.to_string(part.position + 1)
        <> " of "
        <> int.to_string(list.length(split.parts))
        <> " of work that another turn of the agent split (turn "
        <> split.lead_turn_id
        <> "). Your answer goes back to it: answer with the result of this part only.\n\n"
        <> work.instructions
      use _ <- result.try(
        tasks.create(
          board.store,
          board_id: shared.id(board),
          task_id: part.task_id,
          title: work.title,
          body:,
          acceptance: task_assignments.no_review,
          parents: [],
          assignee: Some(shared.agent),
        )
        |> shared.refusable
        |> result.map_error(problem),
      )
      shared.get(board, part.task_id) |> result.map_error(problem)
    }
  }
}

/// The agent is written down for the conversation before its message is sent.
fn choose_agent(
  context: Context,
  split: Split,
  part: delegation.Part,
  wanted: String,
) -> Result(Nil, Stop) {
  case split_rights.address(wanted, split.lead_agent) {
    None -> Ok(Nil)
    Some(#(scope, name)) ->
      case
        skill_hub.choose_agent(
          context.db,
          conversation: part.session_id,
          scope:,
          name:,
        )
      {
        Ok(True) -> Ok(Nil)
        Ok(False) -> Error(Later("the conversation of a part has an agent"))
        Error(refusal) -> Error(Later(string.inspect(refusal)))
      }
  }
}

fn refused(refusal: delegation.Refusal) -> Stop {
  case refusal {
    delegation.Invalid(rule:) -> Said(rule)
    delegation.OtherSplit -> Said("this turn has split other work already")
    delegation.NotStored(failure) -> failed(failure)
  }
}

fn failed(failure: storage.Failure) -> Stop {
  Later(string.inspect(failure))
}

fn problem(problem: shared.Problem) -> Stop {
  Later(string.inspect(problem))
}
