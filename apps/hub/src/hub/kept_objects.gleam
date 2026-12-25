//// The objects of the bucket that records of any module name, for the operator and
//// for the hourly task.

import files
import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import images
import objects.{type Bucket}
import pog

/// The records first: an object whose record goes meanwhile is among the dropped
/// then. With those the names fit a copy of the database from the last hours too.
fn names(db: pog.Connection) -> Result(List(String), String) {
  use of_files <- result.try(
    files.object_names(db) |> result.map_error(string.inspect),
  )
  use of_images <- result.try(
    images.object_names(db) |> result.map_error(string.inspect),
  )
  use dropped <- result.map(
    objects.dropped(db) |> result.map_error(string.inspect),
  )
  list.flatten([of_files, of_images, dropped])
}

/// What a copy of the bucket needs, one name in a line.
pub fn for_copy(db: pog.Connection) -> Result(String, String) {
  names(db) |> result.map(string.join(_, "\n"))
}

/// Whether an earlier bucket may go: the bucket of the settings has every object,
/// and it is not the same one under another address.
pub fn report(db: pog.Connection, bucket: Bucket) -> Result(String, String) {
  use is_same <- result.try(
    objects.is_its_earlier(db, bucket) |> result.map_error(string.inspect),
  )
  use <- bool.guard(
    is_same,
    Error(
      "The old settings lead to the same bucket. Remove those settings and delete no bucket.",
    ),
  )
  count(db, bucket)
}

fn count(db: pog.Connection, bucket: Bucket) -> Result(String, String) {
  use kept <- result.try(names(db))
  use missing <- result.try(
    objects.missing(bucket, kept) |> result.map_error(string.inspect),
  )
  let all = int.to_string(list.length(kept))
  case list.length(missing) {
    0 -> Ok("The bucket has all " <> all <> " objects.")
    count ->
      Error(
        "The bucket lacks "
        <> int.to_string(count)
        <> " of "
        <> all
        <> " objects.",
      )
  }
}

/// Copies what only an earlier bucket has. A success means that nothing is
/// missing, so a lost object shows too when there is no earlier one.
pub fn copy(db: pog.Connection, bucket: Bucket) -> Result(Int, String) {
  use copied <- result.try(
    objects.copy_rest(db, bucket) |> result.map_error(string.inspect),
  )
  count(db, bucket) |> result.replace(copied)
}
