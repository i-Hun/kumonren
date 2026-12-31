//// Slice: keep an image for its turn. The caller is not trusted: the bytes
//// alone decide what they are. A repeat of the same bytes changes nothing and
//// is allowed even when the turn is full. The content goes into the bucket
//// between `check` and `keep`.

import gleam/result
import images/domain.{type Image, type Placement}
import images/keep_image/postgres
import images/store.{type StoreError}
import pog.{type Connection} as _

pub type Refusal {
  Rejected(domain.Rejection)
  NotStored(StoreError)
}

/// What would be refused anyway is not uploaded.
pub fn check(
  database: Connection,
  turn_id turn_id: String,
  content content: BitArray,
) -> Result(Placement, Refusal) {
  use image <- result.try(domain.prepare(content) |> result.map_error(Rejected))
  look(database, turn_id, image)
}

/// Looks once more, because others wrote since `check`. The caller holds the
/// turn lock in this transaction.
pub fn keep(
  transaction: Connection,
  turn_id turn_id: String,
  image image: Image,
  object object: String,
) -> Result(Image, Refusal) {
  use checked <- result.try(look(transaction, turn_id, image))
  case checked {
    domain.There(image) -> Ok(image)
    domain.New(image) ->
      postgres.add(transaction, turn_id, image, object)
      |> result.replace(image)
      |> result.map_error(NotStored)
  }
}

fn look(
  database: Connection,
  turn_id: String,
  image: Image,
) -> Result(Placement, Refusal) {
  use names <- result.try(
    postgres.names(database, turn_id) |> result.map_error(NotStored),
  )
  domain.placement(image, names) |> result.map_error(Rejected)
}
