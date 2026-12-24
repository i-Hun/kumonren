//// The settings of the S3 bucket that holds the content of files (ADR-0071).
//// Any S3 server will do, and the hub does not know which one it is. To change
//// it, the settings of the earlier one go to `KUMOREN_S3_OLD_`.

import gleam/option.{None, Some}
import gleam/result
import hub/company.{type Problem}
import objects.{type Bucket, type Settings}
import wisp

type Get =
  fn(String) -> Result(String, Nil)

pub fn read(get: Get) -> Result(Bucket, Problem) {
  use current <- result.try(settings(get, "KUMOREN_S3_"))
  use earlier <- result.map(case get("KUMOREN_S3_OLD_URL") {
    Error(Nil) | Ok("") -> Ok(None)
    Ok(_) -> settings(get, "KUMOREN_S3_OLD_") |> result.map(Some)
  })
  objects.bucket(current, earlier:)
}

fn settings(get: Get, prefix: String) -> Result(Settings, Problem) {
  let required = fn(name) {
    get(prefix <> name) |> result.replace_error(company.Missing(prefix <> name))
  }
  use url <- result.try(required("URL"))
  use region <- result.try(required("REGION"))
  use bucket <- result.try(required("BUCKET"))
  use access_key <- result.try(required("ACCESS_KEY"))
  use secret_key <- result.try(required("SECRET_KEY"))
  objects.settings(url:, region:, bucket:, access_key:, secret_key:)
  |> result.map_error(fn(invalid) {
    company.Invalid(prefix <> objects.setting_name(invalid))
  })
}

/// A wrong key or name stops the hub now and not at the first file. A server that
/// is away may come back, and the rest works without it.
pub fn check(bucket: Bucket) -> Result(Nil, String) {
  case objects.check(bucket) {
    Ok(Nil) -> Ok(Nil)
    Error(objects.TryAgain) ->
      Ok(wisp.log_warning("the S3 bucket does not answer: no files for now"))
    Error(objects.Failed(detail:)) -> Error("the S3 bucket: " <> detail)
  }
}
