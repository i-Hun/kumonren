//// The recorded tool call is the command key, even when a different engine
//// repeats it. The receipt and the effect share one commit.

import autonomy_store
import delegation.{type Part, type Split}
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/executor_access.{type Failure, Claim, Denied, Refused, Unavailable}
import hub/executor_authority
import hub/executor_context
import hub/executor_resume
import hub/executor_turn
import hub/held_call.{type Call}
import hub/reply
import hub/send_reply
import hub/split_delivery
import hub/split_rights
import hub/team_board/shared
import hub/turn_access
import pog
import session_task
import sessions
import storage
import wisp.{type Response}

type Command {
  Command(handle: String, attempt: String, action: String, text: String)
}

fn arguments() -> decode.Decoder(Command) {
  use handle <- decode.field("handle", decode.string)
  use attempt <- decode.field("attempt", decode.string)
  use action <- decode.field("action", decode.string)
  use text <- decode.optional_field("text", "", decode.string)
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  let size = case dict.has_key(fields, "text") {
    True -> 4
    False -> 3
  }
  let valid = case action {
    "inspect" | "stop" -> text == ""
    "steer" -> string.trim(text) != ""
    "resume" -> True
    _ -> False
  }
  let command = Command(handle, attempt, action, text)
  case
    valid
    && dict.size(fields) == size
    && turn_access.is_key(attempt)
    && !string.contains(handle <> text, "\u{0000}")
    && list.length(string.to_utf_codepoints(text)) <= 3000
  {
    True -> decode.success(command)
    False -> decode.failure(command, "executor command")
  }
}

pub fn run(context: Context, call: Call, denied: fn() -> Response) -> Response {
  case json.parse(call.arguments, arguments()) {
    Error(_) ->
      send_reply.done(
        "not controlled: provide handle, attempt and action; steer requires nonempty text, at most 3000 characters",
      )
    Ok(command) ->
      case control(context, call, command) {
        Ok(text) -> send_reply.done(text)
        Error(Refused(reason)) -> send_reply.done("not controlled: " <> reason)
        Error(Denied) -> denied()
        Error(Claim(reason)) -> reply.refuse(reason)
        Error(Unavailable) -> reply.problem("try_again", 503)
      }
  }
}

fn control(
  context: Context,
  call: Call,
  command: Command,
) -> Result(String, Failure) {
  let resume = command.action == "resume"
  use #(group, part) <- result.try(executor_access.target(
    context,
    call.grant,
    command.handle,
    resume,
  ))
  let digest = shared.digest([call.arguments])
  use tx <- storage.transaction(context.database, executor_access.failed)
  // Take the depth row before session or split locks, as split and claim do.
  use _ <- result.try(case resume {
    True ->
      autonomy_store.lock_delegation_depth(tx, group.person)
      |> result.replace(Nil)
      |> result.map_error(executor_access.failed)
    False -> Ok(Nil)
  })
  use _ <- result.try(executor_access.lock(
    tx,
    context,
    call.grant,
    group,
    part,
    resume,
  ))
  use locked <- result.try(
    delegation.find(tx, group.lead_turn_id, group.call_id)
    |> result.map_error(executor_access.failed),
  )
  use group <- result.try(option.to_result(locked, Denied))
  use part <- result.try(
    list.find(group.parts, fn(p) {
      p.task_id == part.task_id && p.instructions != ""
    })
    |> result.replace_error(Denied),
  )
  use prior <- result.try(
    delegation.command(tx, group.lead_turn_id, call.id)
    |> result.map_error(executor_access.failed),
  )
  case prior {
    Some(#(saved, response)) if saved == digest -> Ok(response)
    Some(_) -> Error(Refused("this call was made with other arguments"))
    None -> {
      use _ <- result.try(executor_access.live(tx, call.grant, group))
      // Roll back even a partially opened turn on refusal. Keep deterministic
      // refusals too: an early resume must not take effect on a later retry.
      let outcome =
        storage.transaction(tx, executor_access.failed, fn(inner) {
          apply(inner, context, group, part, command)
        })
      use text <- result.try(case outcome {
        Error(Refused(reason)) -> Ok("not controlled: " <> reason)
        Ok(text) -> Ok(text)
        Error(Denied) | Error(Claim(_)) | Error(Unavailable) -> outcome
      })
      use _ <- result.try(
        delegation.save_command(
          tx,
          group.lead_turn_id,
          call.id,
          command.handle,
          command.attempt,
          command.action,
          digest,
          text,
        )
        |> result.map_error(executor_access.failed),
      )
      use _ <- result.map(executor_access.live(tx, call.grant, group))
      text
    }
  }
}

fn response(
  command: Command,
  attempt: String,
  state: String,
  extra: List(#(String, json.Json)),
) -> String {
  json.object([
    #("handle", json.string(command.handle)),
    #("attempt", json.string(attempt)),
    #("state", json.string(state)),
    ..extra
  ])
  |> json.to_string
}

fn apply(
  tx: pog.Connection,
  context: Context,
  group: Split,
  part: Part,
  command: Command,
) -> Result(String, Failure) {
  use current <- result.try(
    executor_turn.read(tx, part) |> result.map_error(executor_access.failed),
  )
  use turn <- result.try(option.to_result(current, Refused("not started")))
  use <- bool.guard(
    turn.turn_id != command.attempt,
    Error(Refused("stale attempt")),
  )
  let id = turn.turn_id
  let live = turn.state == sessions.Running || turn.state == sessions.Waiting
  case command.action {
    "inspect" -> {
      use #(waiting, _, _) <- result.try(
        session_task.executor_position(tx, part.session_id, id)
        |> result.map_error(executor_access.failed),
      )
      let phase = case waiting && turn.state == sessions.Running {
        True -> sessions.Waiting
        False -> turn.state
      }
      use snapshot <- result.map(
        executor_context.read(tx, id)
        |> result.map_error(executor_access.failed),
      )
      response(command, id, state(phase), [
        #("partial", json.string(snapshot.text)),
        #("uncertain", json.bool(snapshot.uncertain)),
      ])
    }
    "stop" if live -> {
      let turns =
        split_delivery.turns(tx, sessions.turns_per_person, context.webhooks)
      use stopped <- result.map(
        sessions.stop_turn(turns, part.session_id, id)
        |> result.map_error(Claim),
      )
      let status = case stopped {
        sessions.StopAsked -> "stopping"
        sessions.StoppedNow -> "stopped"
      }
      response(command, id, status, [])
    }
    "steer" if live -> {
      use _ <- result.try(executor_access.budget(
        tx,
        context,
        group,
        part,
        id,
        None,
      ))
      let text =
        "Direction from the lead for this assignment only:\n" <> command.text
      use attached <- result.try(
        session_task.attach(tx, part.session_id, id, text)
        |> result.map_error(executor_access.failed),
      )
      use <- bool.guard(attached == None, Error(Refused("attempt ended")))
      Ok(response(command, id, "steered", []))
    }
    "resume" -> {
      use _ <- result.try(case turn.state {
        sessions.Stopped ->
          split_rights.resume(
            executor_authority.reading(tx, context),
            group,
            part,
          )
          |> result.replace(Nil)
          |> result.map_error(fn(stop) {
            case stop {
              split_rights.Refused(_) -> Denied
              split_rights.Unknown -> Unavailable
            }
          })
        sessions.Running
        | sessions.Waiting
        | sessions.Stopping
        | sessions.Failed(_)
        | sessions.Done(..) -> Ok(Nil)
      })
      use next <- result.map(executor_resume.run(
        tx,
        context,
        group,
        part,
        turn,
        command.text,
      ))
      response(command, next, "resumed", [])
    }
    _ -> Error(Refused("attempt is not live"))
  }
}

fn state(found: sessions.State) -> String {
  case found {
    sessions.Running -> "running"
    sessions.Waiting -> "waiting"
    sessions.Stopping -> "stopping"
    sessions.Stopped -> "stopped"
    sessions.Failed(_) -> "failed"
    sessions.Done(..) -> "done"
  }
}
