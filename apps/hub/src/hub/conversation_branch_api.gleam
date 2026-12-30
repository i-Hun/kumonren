//// Start a fresh conversation with a text-only prefix of another conversation.

import gleam/bool
import gleam/dynamic/decode
import gleam/http/request
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/answer_note
import hub/context.{type Context}
import hub/conversation_branch_policy as policy
import hub/file_api
import hub/message_intake
import hub/reply
import session_branches
import sessions
import storage
import wisp.{type Request, type Response}

pub fn create(
  request: Request,
  context: Context,
  actor: String,
  person: String,
  team: Option(String),
  name: String,
  source: String,
) -> Response {
  use <- bool.lazy_guard(actor != person, policy.unavailable)
  use body <- wisp.require_json(request)
  let decoder = {
    use sequence <- decode.field("sequence", decode.int)
    use from <- decode.field("from", decode.string)
    decode.success(#(sequence, from))
  }
  let key = request.get_header(request, "idempotency-key") |> result.unwrap("")
  let command = case decode.run(body, decoder) {
    Ok(#(sequence, "user")) if sequence > 0 ->
      Ok(session_branches.Request(
        source,
        sequence,
        session_branches.UserMessage,
        key,
      ))
    Ok(#(sequence, "assistant")) if sequence > 0 ->
      Ok(session_branches.Request(
        source,
        sequence,
        session_branches.AssistantReply,
        key,
      ))
    _ -> Error(reply.problem("invalid_body", 422))
  }
  let created = {
    use command <- result.try(command)
    use Nil <- result.try(
      session_branches.check(command) |> result.map_error(refused),
    )
    branch(context, person, team, name, command)
  }
  case created {
    Ok(name) -> reply.ok([#("name", json.string(name))], 201)
    Error(response) -> response
  }
}

fn branch(
  context: Context,
  person: String,
  team: Option(String),
  name: String,
  command: session_branches.Request,
) -> Result(String, Response) {
  use tx <- storage.transaction(context.database, fn(failure) {
    refused(message_intake.failed(failure))
  })
  use Nil <- result.try(
    session_branches.lock_source(tx, command.source)
    |> result.map_error(refused),
  )
  use proof <- result.try(policy.read(
    context,
    tx,
    person,
    team,
    name,
    command.source,
  ))
  use replay <- result.try(
    session_branches.replay(tx, command) |> result.map_error(refused),
  )
  case replay {
    Some(name) -> Ok(name)
    None -> {
      // These generated names are also the ids. The local-user route resolves
      // personal conversations by id, not by their row in rights.
      let destination = message_intake.new_turn_id()
      use Nil <- result.try(policy.own(tx, person, team, destination))
      use Nil <- result.try(
        session_branches.copy(
          tx,
          command,
          destination,
          destination,
          proof.model,
          proof.sandbox,
          file_api.without_trailing_files,
          fn(turn, stored) {
            answer_note.for_display(tx, turn, stored)
            |> result.map(fn(display) { display.original })
            |> result.replace_error(sessions.TryAgain)
          },
        )
        |> result.map_error(refused),
      )
      use Nil <- result.try(policy.keep(tx, person, destination, proof))
      Ok(destination)
    }
  }
}

fn refused(reason: sessions.Refusal) -> Response {
  use <- bool.guard(
    reason == sessions.UnknownMessage,
    reply.problem("unknown_message", 404),
  )
  use <- bool.guard(
    reason == sessions.InvalidSequence,
    reply.problem("invalid_body", 422),
  )
  reply.refuse(reason)
}
