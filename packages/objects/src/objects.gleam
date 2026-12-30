//// Large bytes, kept outside of the database in one bucket of an S3 server.
//// An object is written once under a name that nobody else has. It
//// belongs to the record that names it; until there is one, and after the record
//// is gone, the object is a stray, and `sweep` deletes it.
////
//// So a writer does three things: `upload`, then `keep` in the transaction that
//// writes the record, later `drop` in the transaction that deletes the record.

import gleam/crypto
import gleam/option.{type Option, None, Some}
import gleam/result
import objects/copy_rest/handler as copy_objects
import objects/copy_rest/postgres as copy_postgres
import objects/domain
import objects/drop/postgres as drop_postgres
import objects/find_missing/handler as find_missing
import objects/keep/postgres as keep_postgres
import objects/list_dropped/postgres as dropped_postgres
import objects/memory
import objects/ports
import objects/replacing
import objects/s3
import objects/sweep/handler as sweep_objects
import objects/sweep/postgres as sweep_postgres
import objects/upload/postgres as upload_postgres
import pog

/// Where the objects are.
pub type Bucket =
  ports.Bucket

/// Why nothing was done.
pub type Failure {
  /// Not done, or unknown. Safe to ask again.
  TryAgain
  /// A wrong setting or a defect. Asking again will not help.
  Failed(detail: String)
}

/// How to reach one bucket.
pub type Settings =
  s3.Settings

/// The setting that no server could take.
pub type Invalid =
  s3.Invalid

/// `url` is the address of the server without a path. The bucket is there
/// already.
pub fn settings(
  url url: String,
  region region: String,
  bucket bucket: String,
  access_key access_key: String,
  secret_key secret_key: String,
) -> Result(Settings, Invalid) {
  s3.settings(url:, region:, bucket:, access_key:, secret_key:)
}

/// Moves the settings to a directory in the same bucket. An empty prefix is
/// the root.
pub fn with_prefix(
  settings: Settings,
  prefix: String,
) -> Result(Settings, Invalid) {
  s3.with_prefix(settings, prefix)
}

/// The name of the setting that is wrong.
pub fn setting_name(invalid: Invalid) -> String {
  case invalid {
    s3.InvalidUrl -> "URL"
    s3.InvalidRegion -> "REGION"
    s3.InvalidBucket -> "BUCKET"
    s3.InvalidAccessKey -> "ACCESS_KEY"
    s3.InvalidSecretKey -> "SECRET_KEY"
    s3.InvalidPrefix -> "PREFIX"
  }
}

/// The bucket of an S3 server. With an `earlier` one it takes the place of that:
/// what is only there is read from there, and `copy_rest` brings it over. Keep
/// other installations in different, non-overlapping locations.
pub fn bucket(settings: Settings, earlier earlier: Option(Settings)) -> Bucket {
  let current = s3.bucket(settings)
  case earlier {
    Some(earlier) ->
      case s3.is_same(settings, earlier) {
        True -> current
        False -> replacing.bucket(current, s3.bucket(earlier))
      }
    None -> current
  }
}

/// A bucket for tests, which lives as long as the process that made it.
pub const in_memory = memory.bucket

/// Writes the content under a new name. Without a `keep` within a day the object
/// is deleted again. Not inside a transaction.
pub fn upload(
  database: pog.Connection,
  bucket: Bucket,
  content: BitArray,
) -> Result(String, Failure) {
  let random = crypto.strong_random_bytes(16)
  let name = domain.name(content, random)
  // First the note, then the bytes: a crash in between leaves nothing unknown.
  upload_postgres.note(database, name)
  |> result.try(fn(_) { bucket.put(name, content) })
  |> result.replace(name)
  |> result.map_error(failure)
}

/// The record that the caller writes in this transaction owns the object from
/// now on.
pub fn keep(transaction: pog.Connection, name: String) -> Result(Nil, Failure) {
  case keep_postgres.take(transaction, name) {
    Ok(keep_postgres.Taken) -> Ok(Nil)
    // It waited so long that `sweep` was first.
    Ok(keep_postgres.Gone) -> Error(TryAgain)
    Error(error) -> Error(failure(error))
  }
}

/// Whether the key may do what we do in the bucket, and in an earlier one. A wrong
/// key or name is `Failed`. It answers within seconds.
pub fn check(bucket: Bucket) -> Result(Nil, Failure) {
  bucket.check() |> result.map_error(failure)
}

/// The caller deletes the record of the object in this transaction.
pub fn drop(transaction: pog.Connection, name: String) -> Result(Nil, Failure) {
  drop_postgres.note(transaction, name) |> result.map_error(failure)
}

/// The content of an object that has a record. Not inside a transaction.
pub fn read(bucket: Bucket, name: String) -> Result(BitArray, Failure) {
  case bucket.get(name) {
    Ok(Some(content)) ->
      case domain.is_content(name, content) {
        True -> Ok(content)
        False -> Error(Failed("other bytes in object " <> name))
      }
    Ok(None) -> Error(Failed("no object " <> name))
    Error(error) -> Error(failure(error))
  }
}

/// Which of these objects the bucket does not hold, whatever an earlier one does.
/// Without any the earlier one may go, unless it is this one, see
/// `is_its_earlier`, or a hub still writes there.
pub fn missing(
  bucket: Bucket,
  names: List(String),
) -> Result(List(String), Failure) {
  find_missing.handle(bucket, names) |> result.map_error(failure)
}

/// Whether the earlier bucket is this one under another address. Whoever deletes
/// it then deletes everything. It writes an object that `sweep` takes away.
pub fn is_its_earlier(
  database: pog.Connection,
  bucket: Bucket,
) -> Result(Bool, Failure) {
  case bucket.earlier {
    None -> Ok(False)
    Some(earlier) -> {
      use name <- result.try(upload(database, bucket, <<"where am I":utf8>>))
      earlier.get(name)
      |> result.map(option.is_some)
      |> result.map_error(failure)
    }
  }
}

/// Copies what only the earlier bucket holds, if there is one. Returns how many
/// objects.
pub fn copy_rest(
  database: pog.Connection,
  bucket: Bucket,
) -> Result(Int, Failure) {
  copy_objects.handle(bucket, copy_postgres.is_stray(database, _))
  |> result.map_error(failure)
}

/// Deletes the strays that are older. Returns how many are gone.
pub fn sweep(
  database: pog.Connection,
  bucket: Bucket,
  older_than_seconds older_than_seconds: Int,
) -> Result(Int, Failure) {
  sweep_postgres.strays(database, older_than_seconds)
  |> sweep_objects.handle(bucket)
  |> result.map_error(failure)
}

/// Objects whose record went away in the last twelve hours. A copy of the
/// database from that time may still name them.
pub fn dropped(database: pog.Connection) -> Result(List(String), Failure) {
  dropped_postgres.names(database) |> result.map_error(failure)
}

fn failure(failure: ports.Failure) -> Failure {
  case failure {
    ports.Unavailable -> TryAgain
    ports.Defect(detail:) -> Failed(detail)
  }
}
