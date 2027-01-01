//// The tools `generate_image` and `generate_video` of a turn: a description
//// becomes an image or a video, which is paid like a model request and kept as a
//// file that the agent gives to the person. A call that is
//// run again makes no second one. A video takes so long that another engine may
//// have the turn by then: it is kept while the turn goes on, and the repeated
//// call waits for it.

import ffi
import files
import gleam/bool
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/history_api
import hub/media_request
import hub/model_choice
import hub/reply
import hub/send_reply
import hub/split_guard
import hub/turn_access
import hub/video_setting
import identity
import model_media
import sessions
import storage
import unfinished_turn
import usage
import wisp.{type Response}

pub const image = "generate_image"

pub const video = "generate_video"

/// Between two looks for a video that another request makes.
const look_ms = 1000

/// How long a paid file is given to a store that does not take it. With the time
/// to make a video this stays within `video_setting.kept_ms`.
const keep_ms = 25_000

const shape_text =
  "not done: the arguments must be an object with the string \"prompt\" alone"

/// Runs a call that the grant of the turn has.
pub fn run(
  context: Context,
  drawer: model_media.Drawer,
  call: Call,
) -> Response {
  use right <- turn_access.require_claim(context, call.grant)
  let decoder = {
    use prompt <- decode.field("prompt", decode.string)
    decode.success(prompt)
  }
  case json.parse(call.arguments, decoder) {
    Error(_) -> send_reply.done(shape_text)
    Ok(prompt) -> {
      use context <- model_choice.require(context, call.grant)
      // The same for the same call of this turn, so a repeat finds its file.
      let noun = media_request.noun(call.tool)
      let id = media_request.id(noun, call.grant.turn_id, call.id)
      // File names use the prefix and only the first twelve hex digits.
      let name = noun <> string.slice(id, string.length(noun), 13)
      case made(context, call, name) {
        Error(refusal) -> unread(refusal, noun)
        Ok(#(_, Some(file))) -> send_reply.done(done(file, noun))
        Ok(#(name, None)) -> {
          use <- with_room(context, right.person, noun, id)
          draw(context, drawer, call, right.person, noun:, id:, name:, prompt:)
        }
      }
    }
  }
}

/// Room for the largest file is there before anything is paid. A request that
/// was sent before may still bring its file, which then needs none.
fn with_room(
  context: Context,
  person: String,
  noun: String,
  id: String,
  next: fn() -> Response,
) -> Response {
  let room =
    files.has_room(context.database, person_id: person, bytes: files.byte_limit)
  case room {
    Ok(True) -> next()
    Error(refusal) -> unread(refusal, noun)
    Ok(False) ->
      case usage.has_reservation(context.database, id) {
        Ok(True) -> next()
        Ok(False) ->
          send_reply.done(
            "not done: the files of this person leave no room for the "
            <> noun
            <> ", 1 GB is the most. Nothing was paid. Ask the person to remove files first",
          )
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}

/// The file that this call has made before, if it has.
fn made(
  context: Context,
  call: Call,
  name: String,
) -> Result(#(String, Option(files.File)), files.Refusal) {
  use found <- result.map(files.list(
    context.database,
    session_id: call.grant.session_id,
  ))
  let same =
    list.find(found, fn(file) {
      file.turn_id == Some(call.grant.turn_id)
      && string.starts_with(file.name, name <> ".")
    })
  #(name, option.from_result(same))
}

/// Nobody knows whether there is a file, so the engine asks again. A new call
/// would be paid again.
fn unread(refusal: files.Refusal, noun: String) -> Response {
  case refusal == files.TryAgain {
    True -> reply.problem("try_again", 503)
    False -> send_reply.done(not_kept(refusal, noun))
  }
}

fn draw(
  context: Context,
  drawer: model_media.Drawer,
  call: Call,
  person: String,
  noun noun: String,
  id id: String,
  name name: String,
  prompt prompt: String,
) -> Response {
  let grant = call.grant
  let billed = split_guard.billed(context, grant.session_id, grant.turn_id)
  let drawn = {
    use payer <- result.try(result.replace_error(billed, model_media.TryAgain))
    // Keep the original call key even if an upgrade changed who pays.
    // The reservation may be the only record of a send before a crash.
    model_media.draw(
      context.meter(grant, context.answer_route),
      drawer,
      request_id: id,
      turn_id: payer,
      account: context.account,
      period: context.period,
      prompt:,
      turn_limit_micro: context.turn_limit_micro,
      turn_request_limit: context.turn_request_limit,
    )
  }
  case drawn {
    Error(refusal) ->
      case noun == "video" && refusal == model_media.AlreadyRequested {
        True -> await(context, call, id, name)
        False -> refused(refusal, noun, call.tool)
      }
    Ok(model_media.Drawing(content:, extension:, unsettled:)) -> {
      media_request.log_unsettled(unsettled, noun)
      let name = name <> "." <> extension
      let until = ffi.monotonic_ms() + keep_ms
      keep(context, call, person, noun, name, content, until)
    }
  }
}

fn refused(
  refusal: model_media.Refusal,
  noun: String,
  tool: String,
) -> Response {
  media_request.refused(
    refusal,
    noun,
    tool,
    unsendable: "not done: the description is empty or too long",
  )
}

/// The request that was sent before may still bring its video, so nobody has to
/// pay for another one. It only looks: the lease is the matter of the engine.
fn await(context: Context, call: Call, id: String, name: String) -> Response {
  case made(context, call, name) {
    Error(refusal) -> unread(refusal, "video")
    Ok(#(_, Some(file))) -> send_reply.done(done(file, "video"))
    Ok(#(_, None)) -> {
      use <- bool.lazy_guard(is_returned(context, id), fn() {
        let refusal = model_media.NotPaid("already_released")
        refused(refusal, "video", call.tool)
      })
      let meter = context.meter(call.grant, context.answer_route)
      case meter.sent_age_ms(id) {
        Error(_) -> reply.problem("try_again", 503)
        Ok(age_ms) -> {
          use <- bool.lazy_guard(age_ms > video_setting.kept_ms, fn() {
            refused(model_media.AlreadyRequested, "video", call.tool)
          })
          process.sleep(look_ms)
          let again = fn() { await(context, call, id, name) }
          case turn_access.still_holds(context, call.grant) {
            True -> again()
            // This says why, or goes on if it was only a fault.
            False -> {
              use _ <- turn_access.require_claim(context, call.grant)
              again()
            }
          }
        }
      }
    }
  }
}

/// Whether the server refused the request and its money is back. Then no video
/// will come. A failure to look leaves it open.
fn is_returned(context: Context, id: String) -> Bool {
  case usage.series_reservations(context.database, [id]) {
    Ok(found) -> list.any(found, fn(sent) { sent.state == "released" })
    Error(_) -> False
  }
}

/// The content is in the bucket before the turn is locked, as for any file that
/// an agent gives. A store that breaks for a moment must not cost what was paid.
fn keep(
  context: Context,
  call: Call,
  person: String,
  noun: String,
  name: String,
  content: BitArray,
  until: Int,
) -> Response {
  let or_again = fn(answer: fn() -> Response) {
    use <- bool.lazy_guard(ffi.monotonic_ms() >= until, answer)
    process.sleep(look_ms)
    keep(context, call, person, noun, name, content, until)
  }
  let uploaded =
    files.upload(
      context.database,
      context.bucket,
      session_id: call.grant.session_id,
      person_id: person,
      turn_id: Some(call.grant.turn_id),
      name:,
      content:,
      limit: files.paid,
    )
  case uploaded {
    Error(refusal) if refusal == files.TryAgain -> {
      use <- or_again
      send_reply.done(not_kept(refusal, noun))
    }
    Error(refusal) -> send_reply.done(not_kept(refusal, noun))
    Ok(uploaded) if noun == "video" ->
      case keep_paid(context, call, uploaded) {
        Ok(Error(refusal)) if refusal == files.TryAgain -> {
          use <- or_again
          answer(Error(refusal), noun)
        }
        Ok(kept) -> answer(kept, noun)
        Error(refusal) if refusal == sessions.TryAgain -> {
          use <- or_again
          reply.refuse(refusal)
        }
        Error(refusal) -> reply.refuse(refusal)
      }
    Ok(uploaded) -> {
      let answer = answer(_, noun)
      use transaction, _ <- history_api.with_claim(context, call.grant, answer)
      Ok(files.keep(transaction, uploaded))
    }
  }
}

/// Whichever claim holds the turn now: this one was checked before
/// the video was paid, and nothing but its file is written.
fn keep_paid(
  context: Context,
  call: Call,
  uploaded: files.Uploaded,
) -> Result(Result(files.File, files.Refusal), sessions.Refusal) {
  let identity.Grant(session_id:, turn_id:, ..) = call.grant
  use transaction <- storage.transaction(context.database, fn(failure) {
    case failure {
      storage.Unavailable -> sessions.TryAgain
      storage.Constraint(name) -> sessions.StoreDefect("constraint " <> name)
      storage.Defect(detail) -> sessions.StoreDefect(detail)
    }
  })
  use _ <- result.map(unfinished_turn.lock(transaction, session_id:, turn_id:))
  files.keep(transaction, uploaded)
}

fn answer(kept: Result(files.File, files.Refusal), noun: String) -> Response {
  case kept {
    Ok(file) -> send_reply.done(done(file, noun))
    Error(refusal) -> send_reply.done(not_kept(refusal, noun))
  }
}

fn done(file: files.File, noun: String) -> String {
  let look = case noun {
    "image" -> "To look at it yourself, copy it with get_file and view it."
    _ -> "To check it, ask watch_video about it, if you have that tool."
  }
  "made "
  <> file.name
  <> ", "
  <> int.to_string(file.bytes)
  <> " bytes, file ID "
  <> file.id
  <> ". The person gets it with this turn. "
  <> look
}

fn not_kept(refusal: files.Refusal, noun: String) -> String {
  case refusal {
    files.NoRoom ->
      "not done: the files of this person take 1 GB, so the "
      <> noun
      <> " was not kept"
    files.TryAgain ->
      "not done: the "
      <> noun
      <> " is made and paid for, but the file store did not take it, so it is lost. A new call is paid again"
    files.InvalidName | files.Empty | files.TooLarge ->
      "not done: no usable " <> noun
    files.Failed(detail:) -> {
      wisp.log_error(noun <> " not kept: " <> detail)
      "not done: the " <> noun <> " was not kept"
    }
  }
}
