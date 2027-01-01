//// The files of a conversation in the public API, and how a message names them.
//// The route has checked that the session is the person's own: for anybody else
//// neither the conversation nor its files exist.
////
//// A browser never opens a file as a page of the hub: every download is an
//// attachment of one type that the hub sets, whatever the file claims to be.

import audit
import files.{type File}
import gleam/bool
import gleam/bytes_tree
import gleam/http/response
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/regexp
import gleam/result
import gleam/string
import gleam/uri
import hub/access
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/shared_conversation
import hub/turn_access
import people.{type Person}
import sessions
import wisp.{type Request, type Response}

/// Keeps the body as a file. A repeat gives the same id and keeps nothing new,
/// and a body that was cut or is too long never gets here.
pub fn upload(
  request: Request,
  context: Context,
  person: Person,
  session_id: String,
) -> Response {
  use <- require_id(session_id)
  use channel <- shared_conversation.channel(context.database, session_id)
  use <- bool.lazy_guard(channel != None, fn() {
    reply.refuse(sessions.SharedConversation)
  })
  let name =
    wisp.get_query(request) |> list.key_find("name") |> result.unwrap("")
  let request = wisp.set_max_body_size(request, files.byte_limit)
  use content <- wisp.require_bit_array_body(request)
  // Without a sandbox no agent could open it.
  use <- bool.lazy_guard(option.is_none(access.sandbox(context)), fn() {
    reply.problem("no_sandbox", 409)
  })
  let kept =
    files.attach(
      context.database,
      context.bucket,
      session_id:,
      person_id: person.id,
      name:,
      content:,
    )
  case kept {
    Ok(file) -> reply.ok(fields(file), 200)
    Error(refusal) -> refused(refusal)
  }
}

pub fn index(
  context: Context,
  _person: Person,
  session_id: String,
  _values: List(String),
) -> Response {
  use <- require_id(session_id)
  case files.list(context.database, session_id:) {
    Ok(found) ->
      reply.ok(
        [#("files", json.array(found, fn(file) { json.object(fields(file)) }))],
        200,
      )
    Error(refusal) -> refused(refusal)
  }
}

pub fn download(
  context: Context,
  _person: Person,
  session_id: String,
  values: List(String),
) -> Response {
  use file_id <- one(session_id, values)
  send(context, session_id, file_id)
}

/// The content of a file as an attachment.
pub fn send(context: Context, session_id: String, file_id: String) -> Response {
  case files.read(context.database, context.bucket, session_id:, file_id:) {
    Error(refusal) -> refused(refusal)
    Ok(None) -> reply.problem("unknown_file", 404)
    Ok(Some(file)) -> {
      wisp.ok()
      |> response.set_header("content-type", "application/octet-stream")
      |> response.set_header(
        "content-disposition",
        "attachment; filename*=UTF-8''" <> encoded(file.name),
      )
      |> response.set_header("x-content-type-options", "nosniff")
      |> response.set_header("content-security-policy", "sandbox")
      |> response.set_body(wisp.Bytes(bytes_tree.from_bit_array(file.content)))
    }
  }
}

/// A quote would end the name, and the other characters have no place in it
/// either. The encoder leaves them all.
fn encoded(name: String) -> String {
  use name, #(character, code) <- list.fold(
    [#("'", "%27"), #("(", "%28"), #(")", "%29"), #("*", "%2A")],
    uri.percent_encode(name),
  )
  string.replace(name, character, code)
}

pub fn remove(
  context: Context,
  person: Person,
  session_id: String,
  values: List(String),
) -> Response {
  use file_id <- one(session_id, values)
  case files.remove(context.database, session_id:, file_id:) {
    Error(refusal) -> refused(refusal)
    Ok(False) -> reply.problem("unknown_file", 404)
    Ok(True) -> {
      let target = record.session_target(person.id, session_id)
      let actor = audit.Person(person.id)
      record.keep(
        context,
        record.action(actor, None, "file.removed", target, audit.Done),
      )
      wisp.no_content()
    }
  }
}

/// The text of a message with a line for each of its files. The files are part
/// of the text, so whatever carries messages carries them too: the history, a
/// correction, a summary and the check of a repeated request. The line gives no
/// right: an id opens a file only in its own conversation.
pub fn named(
  context: Context,
  session_id: String,
  text: String,
  ids: List(String),
  next: fn(String) -> Response,
) -> Response {
  let ids = list.unique(ids)
  use <- bool.lazy_guard(ids == [], fn() { next(text) })
  use <- bool.lazy_guard(list.length(ids) > files.message_limit, fn() {
    reply.problem("too_many_files", 422)
  })
  case files.list(context.database, session_id:) {
    Error(refusal) -> refused(refusal)
    Ok(known) -> {
      let by_id = fn(id) { list.find(known, fn(file) { file.id == id }) }
      case list.try_map(ids, by_id) {
        Ok(found) -> next(with_files(text, found))
        Error(Nil) -> reply.problem("unknown_file", 422)
      }
    }
  }
}

const line_start = "[attached file "

/// The tool `get_file` tells the model how to read these lines.
pub fn with_files(text: String, found: List(File)) -> String {
  let lines =
    list.map(found, fn(file) {
      line_start
      <> file.id
      <> ": "
      <> file.name
      <> ", "
      <> int.to_string(file.bytes)
      <> " bytes]"
    })
  case string.trim(text) {
    "" -> string.join(lines, "\n")
    _ -> string.join([text, "", ..lines], "\n")
  }
}

/// Whether the message has a line carrying an attached file.
pub fn has_files(text: String) -> Bool {
  string.starts_with(text, line_start)
  || string.contains(text, "\n" <> line_start)
}

/// A message without the lines of its files: whoever made a file named it, and
/// that may be the agent.
pub fn without_files(text: String) -> String {
  string.split(text, "\n")
  |> list.filter(fn(line) { !string.starts_with(line, line_start) })
  |> string.join("\n")
}

/// Preserve the typed text and whether files were the entire message, without
/// retaining any part of the attachment footer generated by `with_files`.
pub fn branch_text(text: String) -> #(String, Bool) {
  use <- bool.guard(!has_files(text), #(text, False))
  case
    regexp.from_string(
      "\\A\\[attached file [0-9a-f]{32}: .+, [0-9]+ bytes\\]\\z",
    )
  {
    Error(_) -> #(text, False)
    Ok(annotation) -> {
      let lines = string.split(text, "\n") |> list.reverse
      let #(files, rest) = list.split_while(lines, regexp.check(annotation, _))
      case files, rest {
        [], _ -> #(text, False)
        _, [] -> #("", True)
        _, ["", ..typed] -> #(string.join(list.reverse(typed), "\n"), False)
        _, _ -> #(string.join(list.reverse(rest), "\n"), False)
      }
    }
  }
}

/// The files that a message names and the conversation still has.
pub fn attached(
  context: Context,
  session_id: String,
  text: String,
) -> Result(List(File), files.Refusal) {
  let ids =
    string.split(text, "\n")
    |> list.filter_map(fn(line) {
      use <- bool.guard(!string.starts_with(line, line_start), Error(Nil))
      string.drop_start(line, string.length(line_start))
      |> string.split_once(":")
      |> result.map(fn(parts) { parts.0 })
    })
  use <- bool.guard(ids == [], Ok([]))
  use known <- result.map(files.list(context.database, session_id:))
  list.filter(known, fn(file) { list.contains(ids, file.id) })
}

pub fn fields(file: File) -> List(#(String, Json)) {
  [
    #("id", json.string(file.id)),
    #("name", json.string(file.name)),
    #("bytes", json.int(file.bytes)),
    #("turn_id", json.nullable(file.turn_id, json.string)),
  ]
}

pub fn refused(refusal: files.Refusal) -> Response {
  case refusal {
    files.InvalidName -> reply.problem("invalid_name", 422)
    files.Empty -> reply.problem("empty_file", 422)
    files.TooLarge -> reply.problem("file_too_large", 422)
    files.NoRoom -> reply.problem("no_room_for_files", 409)
    files.TryAgain -> reply.problem("try_again", 503)
    files.Failed(detail:) -> reply.defect("files: " <> detail)
  }
}

fn one(
  session_id: String,
  values: List(String),
  next: fn(String) -> Response,
) -> Response {
  use <- require_id(session_id)
  case values {
    [file_id] -> next(file_id)
    _ -> wisp.not_found()
  }
}

/// The local user names a session by its id, and a file may come before the
/// first message, which would refuse the name.
fn require_id(session_id: String, next: fn() -> Response) -> Response {
  case turn_access.is_key(session_id) {
    True -> next()
    False -> reply.refuse(sessions.InvalidSessionId)
  }
}
