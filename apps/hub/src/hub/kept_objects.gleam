//// The objects of the bucket that records of any module name, for the operator and
//// for the hourly task.

import files
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import images
import objects.{type Bucket}
import pog

fn names(db: pog.Connection) -> Result(List(String), String) {
  use of_files <- result.try(
    files.object_names(db) |> result.map_error(string.inspect),
  )
  use of_images <- result.map(
    images.object_names(db) |> result.map_error(string.inspect),
  )
  list.append(of_files, of_images)
}

/// What a copy of the bucket needs, one name in a line. The records first: an
/// object whose record goes meanwhile is among the dropped then. With those the
/// list fits a copy of the database from the last hours too.
pub fn for_copy(db: pog.Connection) -> Result(String, String) {
  use kept <- result.try(names(db))
  use dropped <- result.map(
    objects.dropped(db) |> result.map_error(string.inspect),
  )
  list.append(kept, dropped) |> string.join("\n")
}

/// Whether the bucket of the settings has them all, or how many it lacks.
pub fn report(db: pog.Connection, bucket: Bucket) -> Result(String, String) {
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
  report(db, bucket) |> result.replace(copied)
}
