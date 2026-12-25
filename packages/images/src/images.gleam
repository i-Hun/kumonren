//// The images that a turn shows to its model. An image is kept once, as it was
//// when the model asked for it, and belongs to its turn: no other turn can
//// name it.

import gleam/option.{type Option}
import gleam/result
import images/domain
import images/find_image/postgres as find_postgres
import images/keep_image/handler as keep
import images/keep_image/postgres as keep_postgres
import images/ports
import pog

/// `sha256` names the image within its turn.
pub type Kept {
  Kept(sha256: String, media_type: String)
}

/// The media type comes from the bytes, not from the model.
pub type Image {
  Image(media_type: String, content: BitArray)
}

/// Why no image was kept or found.
pub type Refusal {
  /// Not a PNG, JPEG, WebP or GIF by its first bytes.
  NotAnImage
  TooLarge
  /// The turn has as many images as it may.
  TooMany
  TryAgain
  Failed(detail: String)
}

/// Bytes of one image.
pub const byte_limit = domain.byte_limit

/// Images of one turn.
pub const turn_limit = domain.turn_limit

/// Whether a text can be the name of an image.
pub const is_name = domain.is_name

/// The caller has locked the turn. The same bytes are kept once.
pub fn keep(
  tx: pog.Connection,
  turn_id turn_id: String,
  content content: BitArray,
) -> Result(Kept, Refusal) {
  let store =
    ports.Store(names: keep_postgres.names(tx, _), add: fn(turn_id, image) {
      keep_postgres.add(tx, turn_id, image)
    })
  case keep.handle(store, turn_id:, content:) {
    Ok(domain.Image(sha256:, media_type:, ..)) -> Ok(Kept(sha256:, media_type:))
    Error(keep.NotAnImage) -> Error(NotAnImage)
    Error(keep.TooLarge) -> Error(TooLarge)
    Error(keep.TooMany) -> Error(TooMany)
    Error(keep.NotStored(error)) -> Error(store_refusal(error))
  }
}

/// `None` when this turn has no such image, whatever other turns have.
pub fn find(
  db: pog.Connection,
  turn_id turn_id: String,
  sha256 sha256: String,
) -> Result(Option(Image), Refusal) {
  find_postgres.find(db, turn_id, sha256)
  |> result.map(
    option.map(_, fn(image: domain.Image) {
      Image(image.media_type, image.content)
    }),
  )
  |> result.map_error(store_refusal)
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}
