//// What the paid media tools of a turn share: the id of a request, and what the
//// model reads when nothing came back.

import gleam/bit_array
import gleam/crypto
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/reply
import hub/send_reply
import model_media
import wisp.{type Response}

/// What a tool gives. It begins the ids of its requests, so it never changes.
pub fn noun(tool: String) -> String {
  case tool {
    "generate_image" -> "image"
    "generate_video" -> "video"
    _ -> "analysis"
  }
}

/// The noun and the digest of an id that `id` made, or of one like it.
pub fn parts(id: String) -> Option(#(String, String)) {
  case string.split_once(id, "-") {
    Ok(#("image", _) as parts)
    | Ok(#("video", _) as parts)
    | Ok(#("analysis", _) as parts) -> Some(parts)
    Ok(_) | Error(Nil) -> None
  }
}

/// Stable across changes of payer, including requests made before shared billing.
pub fn id(noun: String, turn: String, call: String) -> String {
  let digest =
    crypto.hash(crypto.Sha256, <<turn:utf8, "\n":utf8, call:utf8>>)
    |> bit_array.base16_encode
    |> string.lowercase
  noun <> "-" <> string.slice(digest, 0, 32)
}

pub fn log_unsettled(unsettled: Option(String), noun: String) -> Nil {
  case unsettled {
    None -> Nil
    Some(reason) -> wisp.log_error(noun <> " not settled: " <> reason)
  }
}

pub fn refused(
  refusal: model_media.Refusal,
  noun: String,
  tool: String,
  unsendable unsendable: String,
) -> Response {
  case refusal {
    model_media.InvalidRequest -> send_reply.done(unsendable)
    model_media.LimitReached ->
      send_reply.done(
        "not done: a spend limit or the limit of this turn is reached",
      )
    model_media.AlreadyRequested if noun == "analysis" ->
      send_reply.done(
        "not done: this question was sent before and may be paid for. An answer "
        <> "to it is not kept, so it is lost, even if the server still works on "
        <> "it. A new call is paid again",
      )
    model_media.AlreadyRequested ->
      send_reply.done(
        "not done: this call was sent before, may be paid for and brought no "
        <> noun
        <> ". A new call is paid again",
      )
    model_media.TryAgain -> reply.problem("try_again", 503)
    model_media.NotPaid("already_released") ->
      send_reply.done(
        "not done: this call was tried before, cost nothing and brought no "
        <> noun
        <> ". Make a new call to try again",
      )
    model_media.NotPaid(detail:) -> {
      wisp.log_warning(noun <> " not paid: " <> detail)
      send_reply.done("not done: this turn may not use " <> tool)
    }
    model_media.Unbilled(code:) -> {
      wisp.log_warning(noun <> " refused: " <> code)
      send_reply.done(
        "not done: the server did not take the request ("
        <> code
        <> "); nothing was charged",
      )
    }
    model_media.NoAnswer(code:) -> {
      wisp.log_warning("no " <> noun <> ": " <> code)
      send_reply.done(
        "not done: the server gave no "
        <> noun
        <> " ("
        <> code
        <> "); the price may have been charged",
      )
    }
  }
}
