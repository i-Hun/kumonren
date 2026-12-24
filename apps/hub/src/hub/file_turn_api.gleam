//// The files of a conversation for the agent of a turn: which there are, one of
//// them, and a new one for the person. The agent reaches the files of
//// its own conversation and no other.

import files.{type File, type Refusal}
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/file_api
import hub/history_api
import hub/reply
import hub/turn_access
import hub/written_agent
import identity
import wisp.{type Request, type Response}

/// Bytes of a request with the largest file in base64.
pub const body_limit = 13_500_000

/// Files that one list names. The rest would only fill the context.
const named_limit = 100

type Wanted {
  Names
  Whole(file_id: String)
  Give(name: String, content: BitArray)
}

pub fn call(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- turn_access.require_turn(request, context, turn_id)
  // The files go to a sandbox and come from one.
  use <- bool.lazy_guard(!written_agent.has_sandbox(grant), fn() {
    reply.problem("sandbox_not_allowed", 403)
  })
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(Names) -> {
      use _ <- turn_access.require_running(request, context, turn_id)
      names(context, grant.session_id)
    }
    Ok(Whole(file_id:)) -> {
      use _ <- turn_access.require_running(request, context, turn_id)
      whole(context, grant.session_id, file_id)
    }
    Ok(Give(name:, content:)) -> {
      use _ <- turn_access.require_running(request, context, turn_id)
      give(context, grant, name, content)
    }
  }
}

fn decoder() -> Decoder(Wanted) {
  use action <- decode.field("action", decode.string)
  case action {
    "list" -> decode.success(Names)
    "read" -> {
      use file_id <- decode.field("file", decode.string)
      decode.success(Whole(file_id:))
    }
    "send" -> {
      use name <- decode.field("name", decode.string)
      use text <- decode.field("content", decode.string)
      case bit_array.base64_decode(text) {
        Ok(content) -> decode.success(Give(name:, content:))
        Error(Nil) -> decode.failure(Names, "base64")
      }
    }
    _ -> decode.failure(Names, "action")
  }
}

fn names(context: Context, session_id: String) -> Response {
  case files.list(context.db, session_id:) {
    Error(refusal) -> file_api.refused(refusal)
    Ok([]) -> content("no files in this conversation")
    Ok(found) -> {
      let older = int.max(0, list.length(found) - named_limit)
      let lines = list.drop(found, older) |> list.map(line)
      case older {
        0 -> lines
        _ -> ["the newest files, without " <> int.to_string(older), ..lines]
      }
      |> string.join("\n")
      |> content
    }
  }
}

fn line(file: File) -> String {
  let from = case file.turn_id {
    Some(_) -> "from you"
    None -> "from the person"
  }
  file.id
  <> " "
  <> file.name
  <> ", "
  <> int.to_string(file.bytes)
  <> " bytes, "
  <> from
}

fn content(text: String) -> Response {
  reply.ok([#("content", json.string(text))], 200)
}

fn whole(context: Context, session_id: String, file_id: String) -> Response {
  case files.read(context.db, context.bucket, session_id:, file_id:) {
    Error(refusal) -> file_api.refused(refusal)
    Ok(None) -> reply.problem("unknown_file", 404)
    Ok(Some(file)) -> {
      let content = bit_array.base64_encode(file.content, True)
      reply.ok(
        [
          #("name", json.string(file.name)),
          #("content", json.string(content)),
        ],
        200,
      )
    }
  }
}

/// The content is in the bucket before the turn is locked. The lock then keeps a
/// file of an engine that lost the turn out.
fn give(
  context: Context,
  grant: identity.Grant,
  name: String,
  content: BitArray,
) -> Response {
  use <- turn_access.require_person(context, grant)
  let identity.Grant(session_id:, turn_id:, ..) = grant
  case access.owner_of(context, session_id) {
    Error(Nil) -> reply.problem("try_again", 503)
    Ok(person_id) -> {
      let uploaded =
        files.upload(
          context.db,
          context.bucket,
          session_id:,
          person_id:,
          turn_id: Some(turn_id),
          name:,
          content:,
        )
      case uploaded {
        Error(refusal) -> file_api.refused(refusal)
        Ok(uploaded) -> {
          use tx, _ <- history_api.with_claim(context, grant, given)
          Ok(files.keep(tx, uploaded))
        }
      }
    }
  }
}

fn given(kept: Result(File, Refusal)) -> Response {
  case kept {
    Ok(file) -> reply.ok(file_api.fields(file), 200)
    Error(refusal) -> file_api.refused(refusal)
  }
}
