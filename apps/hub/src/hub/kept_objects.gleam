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

/// Why the objects are not listed, not copied or not all here.
pub type Failure {
  FilesNotListed(files.Refusal)
  ImagesNotListed(images.Refusal)
  BucketFailed(objects.Failure)
  /// The earlier bucket is this one under another address.
  SameBucket
  /// The bucket lacks some of the objects that records name.
  Lacks(missing: Int, all: Int)
}

/// For the terminal, the log and the record of the job.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    FilesNotListed(refusal) -> string.inspect(refusal)
    ImagesNotListed(refusal) -> string.inspect(refusal)
    BucketFailed(failure) -> string.inspect(failure)
    SameBucket ->
      "The old settings lead to the same bucket. Remove those settings and delete no bucket."
    Lacks(missing:, all:) ->
      "The bucket lacks "
      <> int.to_string(missing)
      <> " of "
      <> int.to_string(all)
      <> " objects."
  }
}

/// The records first: an object whose record goes meanwhile is among the dropped
/// then. With those the names fit a copy of the database from the last hours too.
fn names(database: pog.Connection) -> Result(List(String), Failure) {
  use of_files <- result.try(
    files.object_names(database) |> result.map_error(FilesNotListed),
  )
  use of_images <- result.try(
    images.object_names(database) |> result.map_error(ImagesNotListed),
  )
  use dropped <- result.map(
    objects.dropped(database) |> result.map_error(BucketFailed),
  )
  list.flatten([of_files, of_images, dropped])
}

/// What a copy of the bucket needs, one name in a line.
pub fn for_copy(database: pog.Connection) -> Result(String, Failure) {
  names(database) |> result.map(string.join(_, "\n"))
}

/// Whether an earlier bucket may go: the bucket of the settings has every object,
/// and it is not the same one under another address.
pub fn report(
  database: pog.Connection,
  bucket: Bucket,
) -> Result(String, Failure) {
  use is_same <- result.try(
    objects.is_its_earlier(database, bucket) |> result.map_error(BucketFailed),
  )
  use <- bool.guard(is_same, Error(SameBucket))
  count(database, bucket)
}

fn count(database: pog.Connection, bucket: Bucket) -> Result(String, Failure) {
  use kept <- result.try(names(database))
  use missing <- result.try(
    objects.missing(bucket, kept) |> result.map_error(BucketFailed),
  )
  let all = list.length(kept)
  case list.length(missing) {
    0 -> Ok("The bucket has all " <> int.to_string(all) <> " objects.")
    count -> Error(Lacks(missing: count, all:))
  }
}

/// Copies what only an earlier bucket has. A success means that nothing is
/// missing, so a lost object shows too when there is no earlier one.
pub fn copy(database: pog.Connection, bucket: Bucket) -> Result(Int, Failure) {
  use copied <- result.try(
    objects.copy_rest(database, bucket) |> result.map_error(BucketFailed),
  )
  count(database, bucket) |> result.replace(copied)
}
