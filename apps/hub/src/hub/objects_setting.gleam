//// The settings of the S3 bucket that holds the content of files (ADR-0071).
//// Any S3 server will do, and the hub does not know which one it is. To change
//// it, the settings of the earlier one go to `KUMONREN_S3_OLD_`.

import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Problem}
import objects.{type Bucket, type Settings}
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

/// Gives the bucket, or the first setting that is missing or wrong.
pub fn read(get: Get) -> Result(Bucket, Problem) {
  use current <- result.try(settings(get, "KUMONREN_S3_"))
  use earlier <- result.map(case get("KUMONREN_S3_OLD_URL") {
    None | Some("") -> Ok(None)
    Some(_) -> settings(get, "KUMONREN_S3_OLD_") |> result.map(Some)
  })
  objects.bucket(current, earlier:)
}

fn settings(get: Get, prefix: String) -> Result(Settings, Problem) {
  let required = fn(name: String) {
    get(prefix <> name) |> option.to_result(company.Missing(prefix <> name))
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
pub fn check(bucket: Bucket) -> Result(Nil, Refusal) {
  case objects.check(bucket) {
    Ok(Nil) -> Ok(Nil)
    Error(objects.TryAgain) ->
      Ok(wisp.log_warning("the S3 bucket does not answer: no files for now"))
    Error(objects.Failed(detail:)) -> Error(Refused(detail:))
  }
}
