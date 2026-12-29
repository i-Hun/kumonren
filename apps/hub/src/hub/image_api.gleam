//// The images that a turn shows to its model. The engine is not trusted with
//// what they are: the hub looks at the bytes itself.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context}
import hub/history_api
import hub/model_choice
import hub/reply
import hub/turn_access
import images
import models
import wisp.{type Request, type Response}

/// Bytes of a request with the largest image in base64.
pub const body_limit = 2_700_000

/// How long the images of one model request are asked for again.
const patience_ms = 20_000

const pause_ms = 1000

/// Keeps an image and gives its name. A repeat of the same bytes keeps nothing
/// new.
pub fn keep(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use context <- model_choice.require(context, grant)
  use <- bool.lazy_guard(models.image_tokens(context.route) == 0, fn() {
    reply.problem("images_not_allowed", 409)
  })
  use body <- wisp.require_json(request)
  let decoder = {
    use text <- decode.field("content", decode.string)
    case bit_array.base64_decode(text) {
      Ok(content) -> decode.success(content)
      Error(Nil) -> decode.failure(<<>>, "base64")
    }
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(content) -> {
      use _ <- turn_access.require_running(request, context, turn_id)
      // The bytes are in the bucket before the turn is locked. The lock keeps two
      // images from passing the limit, and an engine that lost the turn out.
      case images.upload(context.database, context.bucket, turn_id:, content:) {
        Error(refusal) -> answer(Error(refusal))
        Ok(uploaded) -> {
          use transaction, _ <- history_api.with_claim(context, grant, answer)
          Ok(images.keep(transaction, uploaded))
        }
      }
    }
  }
}

fn answer(kept: Result(images.Kept, images.Refusal)) -> Response {
  case kept {
    Ok(images.Kept(sha256:, media_type:)) ->
      reply.ok(
        [
          #("sha256", json.string(sha256)),
          #("media_type", json.string(media_type)),
        ],
        200,
      )
    Error(images.NotAnImage) -> reply.problem("not_an_image", 422)
    Error(images.TooLarge) -> reply.problem("image_too_large", 422)
    Error(images.TooMany) -> reply.problem("too_many_images", 409)
    Error(images.TryAgain) -> reply.problem("try_again", 503)
    Error(images.Failed(detail:)) -> reply.defect("images: " <> detail)
  }
}

/// Gives the images of one turn to a model request of that turn.
pub fn of_turn(context: Context, turn_id: String) -> models.ImageSource {
  let deadline_ms = ffi.monotonic_ms() + patience_ms
  fn(name: String) {
    case find(context, turn_id, name, deadline_ms:) {
      Ok(Some(images.Image(media_type:, content:))) ->
        Ok(models.image(media_type, content))
      Ok(None) -> Error(models.unknown_image)
      Error(refusal) ->
        Error(models.images_unavailable(string.inspect(refusal)))
    }
  }
}

/// A refusal here ends the turn, and a bucket that restarts is back in seconds.
fn find(
  context: Context,
  turn_id: String,
  name: String,
  deadline_ms deadline_ms: Int,
) -> Result(Option(images.Image), images.Refusal) {
  let found =
    images.find(context.database, context.bucket, turn_id:, sha256: name)
  let is_late = ffi.monotonic_ms() + pause_ms > deadline_ms
  use <- bool.guard(is_late || found != Error(images.TryAgain), found)
  process.sleep(pause_ms)
  find(context, turn_id, name, deadline_ms:)
}
