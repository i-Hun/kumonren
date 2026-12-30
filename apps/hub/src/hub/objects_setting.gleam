//// The settings of the S3 bucket that holds the content of files.
//// Any S3 server will do, and the hub does not know which one it is. To change
//// it, the settings of the earlier one go to `KUMONREN_S3_OLD_`.

import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company.{type Problem}
import objects.{type Bucket, type Settings}
import secret_store
import wisp

type Get =
  fn(String) -> Option(String)

/// The server answers, and the hub cannot use the bucket.
pub type Refusal {
  Refused(detail: String)
}

/// For the log of a start that failed.
pub fn refusal_to_string(refusal: Refusal) -> String {
  "the S3 bucket: " <> refusal.detail
}

const current_env = "KUMONREN_S3_"

const old_env = "KUMONREN_S3_OLD_"

const connection = ["URL", "REGION", "BUCKET", "ACCESS_KEY", "SECRET_KEY"]

/// Where an installation from before prefixes had its files, see `previous`.
const default_old_url = "KUMONREN_S3_DEFAULT_OLD_URL"

/// The settings that make the current and the previous connection.
pub fn connections() -> List(String) {
  use scope <- list.flat_map([current_env, old_env])
  list.map(connection, fn(field) { scope <> field })
}

/// What of one connection stays in the secret store has to be in one secret
/// there: only that is read as of one revision. Two secrets can show the same
/// text in two readings and still be of two rotations. The address that stands
/// in for the previous one is written out.
pub fn one_record(
  environment: Dict(String, String),
) -> Result(Nil, secret_store.NotRead) {
  use Nil <- result.try(case dict.get(environment, default_old_url) {
    Ok("vault:" <> _) ->
      Error(secret_store.NotRead(default_old_url, "has to be written out"))
    Ok(_) | Error(_) -> Ok(Nil)
  })
  use scope <- list.try_each([current_env, old_env])
  let stored =
    list.filter_map(connection, fn(field) {
      let name = scope <> field
      case dict.get(environment, name) {
        Ok("vault:" <> place) -> {
          let path = string.split(place, "#") |> list.first
          Ok(#(name, result.unwrap(path, place)))
        }
        Ok(_) | Error(_) -> Error(Nil)
      }
    })
  case stored {
    [] -> Ok(Nil)
    [#(_, first), ..others] ->
      case list.find(others, fn(one) { one.1 != first }) {
        Ok(#(name, _)) ->
          Error(secret_store.NotRead(
            name,
            "has to be in one secret with the rest of its connection",
          ))
        Error(Nil) -> Ok(Nil)
      }
  }
}

/// Gives the bucket, or the first setting that is missing or wrong.
pub fn read(get: Get) -> Result(Bucket, Problem) {
  let prefix = option.unwrap(get(current_env <> "PREFIX"), "")
  use url <- result.try(
    get(current_env <> "URL")
    |> option.to_result(company.Missing(current_env <> "URL")),
  )
  use current <- result.try(settings(get, current_env, url, prefix))
  use earlier <- result.map(previous(get, current, prefix))
  objects.bucket(current, earlier:)
}

fn previous(
  get: Get,
  current: Settings,
  prefix: String,
) -> Result(Option(Settings), Problem) {
  case get(old_env <> "URL"), get(old_env <> "PREFIX") {
    Some(url), old_prefix if url != "" ->
      settings(get, old_env, url, option.unwrap(old_prefix, ""))
      |> result.map(Some)
    _, Some(old_prefix) ->
      scope(current, old_env, old_prefix) |> result.map(Some)
    None, None if prefix == "" ->
      // Compose used to assume the bundled bucket was the old root.
      case get(default_old_url) {
        Some(url) if url != "" ->
          settings(get, old_env, url, "") |> result.map(Some)
        None | Some(_) -> Ok(None)
      }
    _, None -> Ok(None)
  }
}

fn settings(
  get: Get,
  env: String,
  url: String,
  prefix: String,
) -> Result(Settings, Problem) {
  let required = fn(name: String) {
    get(env <> name) |> option.to_result(company.Missing(env <> name))
  }
  use region <- result.try(required("REGION"))
  use bucket <- result.try(required("BUCKET"))
  use access_key <- result.try(required("ACCESS_KEY"))
  use secret_key <- result.try(required("SECRET_KEY"))
  use settings <- result.try(
    objects.settings(url:, region:, bucket:, access_key:, secret_key:)
    |> result.map_error(fn(invalid) {
      company.Invalid(env <> objects.setting_name(invalid))
    }),
  )
  scope(settings, env, prefix)
}

fn scope(
  settings: Settings,
  env: String,
  prefix: String,
) -> Result(Settings, Problem) {
  objects.with_prefix(settings, prefix)
  |> result.map_error(fn(invalid) {
    company.Invalid(env <> objects.setting_name(invalid))
  })
}

/// A wrong key or name stops the hub now and not at the first file. A server that
/// is away may come back, and the rest works without it.
pub fn check(bucket: Bucket) -> Result(Nil, Refusal) {
  case objects.check(bucket) {
    Ok(Nil) -> Ok(Nil)
    Error(objects.TryAgain) ->
      Ok(wisp.log_warning("the S3 bucket does not answer: no files for now"))
    Error(objects.Failed(detail:)) -> Error(Refused(detail:))
  }
}
