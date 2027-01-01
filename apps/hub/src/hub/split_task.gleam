//// The tool `split_task`: the lead splits its work into tasks of the
//// board of its team, or of its person, each the turn of an executor in a
//// conversation of its own. A held call waits without an engine; a background call returns handles.

import delegation.{type Split, type Work}
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/agent_powers
import hub/context.{type Context}
import hub/executor_access
import hub/executor_turn
import hub/held_call.{type Call}
import hub/reply
import hub/send_reply
import hub/split_admission
import hub/split_parts.{type Found}
import hub/split_rights.{type Lead}
import hub/split_start
import hub/team_board/shared
import hub/team_board/start
import sessions
import storage
import wisp.{type Response}

const shape_text =
  "not split: provide parts with title, instructions and agent, integer wait_minutes and an optional boolean background"

type Stop {
  /// The model reads why nothing was split.
  Said(text: String)
  ClaimRefused(sessions.Refusal)
  /// Nobody knows now, or a step failed: the same call may come again.
  Later(detail: String)
}

pub fn run(context: Context, call: Call, denied: fn() -> Response) -> Response {
  case
    split_rights.lead(context, call.grant)
    |> result.try(split_rights.may_create(context, _))
  {
    Error(split_rights.Refused(_)) -> denied()
    Error(split_rights.Unknown) -> reply.problem("try_again", 503)
    Ok(lead) -> dispatch(context, call, lead)
  }
}

fn dispatch(context: Context, call: Call, lead: Lead) -> Response {
  case go(context, call, lead) {
    Ok(response) -> response
    Error(Said(text)) -> send_reply.done("not split: " <> text)
    Error(ClaimRefused(reason)) -> reply.refuse(reason)
    Error(Later(detail)) -> {
      wisp.log_warning("split_task: " <> detail)
      reply.problem("try_again", 503)
    }
  }
}

fn go(context: Context, call: Call, lead: Lead) -> Result(Response, Stop) {
  case json.parse(call.arguments, arguments()) {
    Error(_) -> Ok(send_reply.done(shape_text))
    Ok(#(works, wait_minutes, background)) -> {
      let digest = delegation.digest(works, wait_minutes)
      use found <- result.try(lookup(context, call, digest, background))
      use split <- result.try(case found {
        Some(split)
          if split.digest == digest && split.background == background
        -> Ok(split)
        Some(_) -> Error(refused(delegation.OtherSplit))
        // What holds for new work changes nothing for a split that was made.
        None -> {
          use _ <- result.try(
            delegation.check(works, wait_minutes) |> result.map_error(refused),
          )
          use _ <- result.try(
            split_admission.agents(context, lead, works)
            |> result.map_error(fn(pair) { part_error(pair.0, pair.1) }),
          )
          create(context, call, lead, works, wait_minutes, digest, background)
        }
      })
      resume(context, lead, split, works)
    }
  }
}

/// A pre-upgrade hold has no call key in delegation. The engine replays
/// dispatched calls before making new ones. Bind only the matching replay;
/// keep a closed call replayable if its response was lost before journaling.
fn lookup(
  context: Context,
  call: Call,
  digest: String,
  background: Bool,
) -> Result(option.Option(Split), Stop) {
  let turn = call.grant.turn_id
  let find = fn(key) {
    delegation.find(context.database, turn, key) |> result.map_error(failed)
  }
  use existing <- result.try(find(call.id))
  case existing {
    Some(_) -> Ok(existing)
    None -> {
      use legacy <- result.try(find(""))
      case legacy {
        None -> Ok(None)
        Some(old) -> {
          use events <- result.try(
            history.read_history(context.history, turn)
            |> result.map_error(fn(reason) { Later(string.inspect(reason)) }),
          )
          let original = legacy_call(events, old.digest)
          case old.closed, original {
            True, Some(key) if key == call.id -> Ok(Some(old))
            True, _ -> Ok(None)
            False, None if old.digest != digest || background ->
              Error(refused(delegation.OtherSplit))
            False, _ -> {
              // Without a journal only a matching blocking replay can bind.
              let key = option.unwrap(original, call.id)
              use _ <- result.try(
                delegation.bind_legacy(context.database, turn, key, old.digest)
                |> result.map_error(failed),
              )
              find(call.id)
            }
          }
        }
      }
    }
  }
}

/// Before call keys there could be only one split. A proposed but skipped
/// call, or a held question, is not its dispatch.
fn legacy_call(
  events: List(history.Recorded),
  digest: String,
) -> option.Option(String) {
  list.find_map(events, fn(row) {
    case row.event {
      history.Said(history.ModelReply(tool_calls: calls, ..)) ->
        list.find_map(calls, fn(call) {
          case call.name == agent_powers.split_task {
            False -> Error(Nil)
            True ->
              case json.parse(call.arguments, arguments()) {
                Ok(#(parts, wait, False)) ->
                  case
                    delegation.digest(parts, wait) == digest
                    && list.any(events, fn(event) {
                      event.event == history.CallStarted(call.id)
                    })
                  {
                    True -> Ok(call.id)
                    False -> Error(Nil)
                  }
                Ok(#(_, _, True)) | Error(_) -> Error(Nil)
              }
          }
        })
      history.Said(history.User(_))
      | history.Said(history.System(_))
      | history.Said(history.ToolResult(..))
      | history.CallStarted(_)
      | history.CallHeld(_)
      | history.Compacted(_) -> Error(Nil)
    }
  })
  |> option.from_result
}

fn arguments() -> decode.Decoder(#(List(Work), Int, Bool)) {
  let part = {
    use title <- decode.field("title", decode.string)
    use instructions <- decode.field("instructions", decode.string)
    use agent <- decode.field("agent", decode.string)
    use role <- decode.optional_field("role", "", decode.string)
    decode.success(delegation.Work(title:, instructions:, agent:, role:))
  }
  use parts <- decode.field("parts", decode.list(part))
  use wait_minutes <- decode.field("wait_minutes", decode.int)
  use background <- decode.optional_field("background", False, decode.bool)
  decode.success(#(parts, wait_minutes, background))
}

fn create(
  context: Context,
  call: Call,
  lead: Lead,
  works: List(Work),
  wait_minutes: Int,
  digest: String,
  background: Bool,
) -> Result(Split, Stop) {
  let person = lead.right.person
  let team = lead.team
  let board = split_start.board(context, person, team)
  use parts <- result.try(
    list.index_map(works, fn(work, position) { #(work, position) })
    |> list.try_map(fn(entry) {
      let #(work, position) = entry
      let task_id = delegation.task_id(call.grant.turn_id, call.id, position)
      let name = shared.conversation_name(1, task_id)
      use session_id <- result.map(
        start.conversation(board, person, name)
        |> result.map_error(fn(refusal) { Later(string.inspect(refusal)) }),
      )
      delegation.Part(
        position:,
        task_id:,
        session_id:,
        title: work.title,
        instructions: instructions(work),
        agent: work.agent,
      )
    }),
  )
  let version = option.unwrap(call.grant.written_agent, "")
  use transaction <- storage.transaction(context.database, failed)
  use _ <- result.try(
    split_admission.check(transaction, context, call.grant, lead, works)
    |> result.map_error(admission_error),
  )
  use _ <- result.try(
    split_start.pin(transaction, shared.id(board), call.grant.model, parts)
    |> result.map_error(fn(problem) { Later(string.inspect(problem)) }),
  )
  delegation.add(
    transaction,
    delegation.New(
      lead_turn_id: call.grant.turn_id,
      call_id: call.id,
      background:,
      lead_session_id: call.grant.session_id,
      person:,
      team:,
      digest:,
      lead_agent: version,
      lead_model: call.grant.model,
      wait_seconds: wait_minutes * 60,
    ),
    parts,
  )
  |> result.map_error(refused)
}

fn admission_error(reason: split_admission.Failure) -> Stop {
  case reason {
    split_admission.PartDenied(work, stop) -> part_error(work, stop)
    split_admission.Authority(reason) ->
      case reason {
        executor_access.Denied -> ClaimRefused(sessions.TurnStopped)
        executor_access.Claim(refusal) -> ClaimRefused(refusal)
        executor_access.Refused(detail) -> Said(detail)
        executor_access.Unavailable ->
          Later("delegation authority is not known")
      }
  }
}

fn instructions(work: Work) -> String {
  case work.role {
    "" -> work.instructions
    role ->
      "Temporary role for this part only (no tools or skills granted): "
      <> role
      <> "\n\n"
      <> work.instructions
  }
}

fn part_error(work: Work, stop: split_rights.Stop) -> Stop {
  case stop {
    split_rights.Refused(why) -> Said("part \"" <> work.title <> "\": " <> why)
    split_rights.Unknown -> Later("the agent of a part is not known")
  }
}

/// A crash can leave some messages unsent. Check all of those before sending
/// any, but never require a new publication to collect an existing turn.
fn resume(
  context: Context,
  lead: Lead,
  split: Split,
  works: List(Work),
) -> Result(Response, Stop) {
  let over = split.closed || split.expired
  // Older splits retain their original task and session ids. Their held
  // arguments are the only copy of instructions not yet sent to the board.
  let parts = case split.parts {
    [delegation.Part(instructions: "", ..), ..] if !over ->
      list.map2(split.parts, works, fn(part, work) {
        delegation.Part(
          ..part,
          instructions: instructions(work),
          agent: work.agent,
        )
      })
    _ -> split.parts
  }
  use started <- result.try(case over {
    True -> Ok(Ok(Nil))
    False -> {
      use seen <- result.try(found(context, split))
      use _ <- result.try(
        list.try_each(list.zip(seen, works), fn(entry) {
          case entry.0.turn {
            None ->
              split_admission.agents(context, lead, [entry.1])
              |> result.map_error(fn(pair) { part_error(pair.0, pair.1) })
            Some(_) -> Ok(Nil)
          }
        }),
      )
      Ok(split_parts.start(context, split, parts))
    }
  })
  case split.background {
    True -> {
      // The split is already durable. The board pass will retry a missing
      // opening even if this engine never makes the call again.
      case started {
        Ok(Nil) -> Nil
        Error(detail) ->
          wisp.log_warning("split_task: " <> string.inspect(detail))
      }
      use handles <- result.try(
        executor_turn.handles(context.database, parts)
        |> result.map_error(failed),
      )
      Ok(send_reply.done(json.to_string(json.object([#("parts", handles)]))))
    }
    False -> {
      use _ <- result.try(result.map_error(started, start_failure))
      use found <- result.try(found(context, split))
      case over || split_parts.all_ended(found) {
        True -> deliver(context, split, found)
        False -> Ok(send_reply.waiting())
      }
    }
  }
}

fn start_failure(problem: split_start.Failure) -> Stop {
  use <- bool.guard(
    problem == split_start.BoardProblem(shared.Turn(sessions.ModelUnavailable)),
    Said("the model of a part is no longer available"),
  )
  use <- bool.guard(
    problem == split_start.BoardProblem(shared.Turn(sessions.ModelNotSelected)),
    Said("choose a model for the part on the board"),
  )
  Later(string.inspect(problem))
}

fn found(context: Context, split: Split) -> Result(List(Found), Stop) {
  split_parts.found(context, split)
  |> result.replace_error(Later("the parts are not known"))
}

fn deliver(
  context: Context,
  split: Split,
  seen: List(Found),
) -> Result(Response, Stop) {
  use _ <- result.try(
    split_parts.stop(context, seen)
    |> result.replace_error(Later("an executor was not stopped")),
  )
  use now <- result.try(found(context, split))
  let text = split_parts.report(split, now)
  use _ <- result.map(
    delegation.close(context.database, split.lead_turn_id, split.call_id)
    |> result.map_error(failed),
  )
  send_reply.done(text)
}

fn refused(refusal: delegation.Refusal) -> Stop {
  case refusal {
    delegation.Invalid(rule:) -> Said(rule)
    delegation.OtherSplit -> Said("this call was made with other arguments")
    delegation.NotStored(failure) -> failed(failure)
  }
}

fn failed(failure: storage.Failure) -> Stop {
  Later(string.inspect(failure))
}
