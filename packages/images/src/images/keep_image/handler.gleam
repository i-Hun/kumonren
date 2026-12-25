//// Slice: keep an image for its turn. The caller is not trusted: the bytes
//// alone decide what they are. A repeat of the same bytes changes nothing and
//// is allowed even when the turn is full.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/result
import images/domain.{type Image, Image}
import images/ports.{type Store, type StoreError}

/// Why the image was not kept.
pub type Refusal {
  NotAnImage
  TooLarge
  TooMany
  NotStored(StoreError)
}

/// The caller has locked the turn. The answer is the image as it is kept.
pub fn handle(
  store: Store,
  turn_id turn_id: String,
  content content: BitArray,
) -> Result(Image, Refusal) {
  use <- bool.guard(
    bit_array.byte_size(content) > domain.byte_limit,
    Error(TooLarge),
  )
  use media_type <- result.try(
    domain.media_type(content) |> result.replace_error(NotAnImage),
  )
  let image = Image(sha256: domain.sha256(content), media_type:, content:)
  use names <- result.try(store.names(turn_id) |> result.map_error(NotStored))
  use <- bool.guard(list.contains(names, image.sha256), Ok(image))
  use <- bool.guard(list.length(names) >= domain.turn_limit, Error(TooMany))
  store.add(turn_id, image)
  |> result.replace(image)
  |> result.map_error(NotStored)
}
