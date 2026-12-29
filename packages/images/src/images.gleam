//// The images that a turn shows to its model. An image is kept once, as it was
//// when the model asked for it, and belongs to its turn: no other turn can
//// name it, and the caller removes it when the turn is over. Its content is an
//// object of the bucket.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import images/domain
import images/erase/sql as erase_sql
import images/find_image/postgres as find_postgres
import images/forget_turn/postgres as forget_postgres
import images/keep_image/handler as keep_image
import images/keep_image/postgres as keep_postgres
import images/list_objects/postgres as objects_postgres
import images/list_turns/postgres as turns_postgres
import images/ports
import images/store
import objects.{type Bucket}
import pog
import storage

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

/// An image whose content is in the bucket and which its turn does not have yet.
pub opaque type Uploaded {
  Uploaded(turn_id: String, image: domain.Image, object: String)
  AlreadyKept(Kept)
}

/// The first half of keeping an image: whether it may be kept, and its content
/// into the bucket. Not inside a transaction. Without a `keep` the content is
/// deleted again after a day.
pub fn upload(
  database: pog.Connection,
  bucket: Bucket,
  turn_id turn_id: String,
  content content: BitArray,
) -> Result(Uploaded, Refusal) {
  use checked <- result.try(
    keep_postgres.open(database)
    |> keep_image.check(turn_id:, content:)
    |> result.map_error(keep_refusal),
  )
  case checked {
    keep_image.There(image) -> Ok(AlreadyKept(kept(image)))
    keep_image.New(image) ->
      objects.upload(database, bucket, content)
      |> store.object
      |> result.map(Uploaded(turn_id, image, _))
      |> result.map_error(store_refusal)
  }
}

/// The second half. The caller has locked the turn in this transaction. The same
/// bytes are kept once.
pub fn keep(
  transaction: pog.Connection,
  uploaded: Uploaded,
) -> Result(Kept, Refusal) {
  case uploaded {
    AlreadyKept(kept) -> Ok(kept)
    Uploaded(turn_id:, image:, object:) ->
      keep_postgres.open(transaction)
      |> keep_image.keep(turn_id:, image:, object:)
      |> result.map(kept)
      |> result.map_error(keep_refusal)
  }
}

/// `None` when this turn has no such image, whatever other turns have.
pub fn find(
  database: pog.Connection,
  bucket: Bucket,
  turn_id turn_id: String,
  sha256 sha256: String,
) -> Result(Option(Image), Refusal) {
  find_postgres.find(database, bucket, turn_id, sha256)
  |> result.map(
    option.map(_, fn(image: domain.Image) {
      Image(image.media_type, image.content)
    }),
  )
  |> result.map_error(store_refusal)
}

/// The turns that have images.
pub fn turns(database: pog.Connection) -> Result(List(String), Refusal) {
  turns_postgres.turns(database) |> result.map_error(store_refusal)
}

/// Deletes the images of a turn that is over and leaves their content to
/// `objects.sweep`. Returns how many there were.
pub fn forget(
  database: pog.Connection,
  turn_id turn_id: String,
) -> Result(Int, Refusal) {
  use transaction <- storage.transaction(database, on_failure: failure)
  forget_postgres.forget(transaction, turn_id)
  |> result.map_error(store_refusal)
}

/// The names of the objects that hold the content of all images, for a copy of
/// the bucket.
pub fn object_names(database: pog.Connection) -> Result(List(String), Refusal) {
  objects_postgres.names(database) |> result.map_error(store_refusal)
}

fn kept(image: domain.Image) -> Kept {
  Kept(sha256: image.sha256, media_type: image.media_type)
}

fn keep_refusal(refusal: keep_image.Refusal) -> Refusal {
  case refusal {
    keep_image.NotAnImage -> NotAnImage
    keep_image.TooLarge -> TooLarge
    keep_image.TooMany -> TooMany
    keep_image.NotStored(error) -> store_refusal(error)
  }
}

fn store_refusal(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain
    ports.StoreDefect(detail:) -> Failed(detail)
  }
}

fn failure(failure: storage.Failure) -> Refusal {
  case failure {
    storage.Unavailable -> TryAgain
    storage.Constraint(name:) -> Failed("constraint " <> name)
    storage.Defect(detail:) -> Failed(detail)
  }
}

/// Deletes the images of these turns in the transaction of the caller and
/// leaves their content to `objects.sweep`.
pub fn erase(
  transaction: pog.Connection,
  turn_ids: List(String),
) -> Result(Nil, storage.Failure) {
  use erased <- result.try(
    erase_sql.erase_images(transaction, turn_ids)
    |> result.map_error(storage.failure),
  )
  use row <- list.try_each(erased.rows)
  objects.drop(transaction, row.object) |> result.map_error(not_dropped)
}

fn not_dropped(failure: objects.Failure) -> storage.Failure {
  case failure {
    objects.TryAgain -> storage.Unavailable
    objects.Failed(detail:) -> storage.Defect(detail)
  }
}
