//// Slice: keep an image for its turn. The caller is not trusted: the bytes
//// alone decide what they are. A repeat of the same bytes changes nothing and
//// is allowed even when the turn is full. The content goes into the bucket
//// between `check` and `keep`.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/result
import images/domain.{type Image, Image}
import images/ports.{type Store, type StoreError}

pub type Refusal {
  NotAnImage
  TooLarge
  TooMany
  NotStored(StoreError)
}

pub type Checked {
  There(Image)
  New(Image)
}

/// What would be refused anyway is not uploaded.
pub fn check(
  store: Store,
  turn_id turn_id: String,
  content content: BitArray,
) -> Result(Checked, Refusal) {
  use <- bool.guard(
    bit_array.byte_size(content) > domain.byte_limit,
    Error(TooLarge),
  )
  use media_type <- result.try(
    domain.media_type(content) |> result.replace_error(NotAnImage),
  )
  look(
    store,
    turn_id,
    Image(sha256: domain.sha256(content), media_type:, content:),
  )
}

/// Looks once more, because others wrote since `check`. The store is the one of
/// a turn that no other writer holds now.
pub fn keep(
  store: Store,
  turn_id turn_id: String,
  image image: Image,
  object object: String,
) -> Result(Image, Refusal) {
  use checked <- result.try(look(store, turn_id, image))
  case checked {
    There(image) -> Ok(image)
    New(image) ->
      store.add(turn_id, image, object)
      |> result.replace(image)
      |> result.map_error(NotStored)
  }
}

fn look(
  store: Store,
  turn_id: String,
  image: Image,
) -> Result(Checked, Refusal) {
  use names <- result.try(store.names(turn_id) |> result.map_error(NotStored))
  use <- bool.guard(list.contains(names, image.sha256), Ok(There(image)))
  use <- bool.guard(list.length(names) >= domain.turn_limit, Error(TooMany))
  Ok(New(image))
}
