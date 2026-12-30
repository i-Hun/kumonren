//// Database and object storage inputs for the generated deployment.

import cli/setup/team_input.{type Inputs, type Problem, Invalid}
import cli/setup/team_settings.{type Settings}
import gleam/bool
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string

pub fn compose(input: Inputs) -> Result(Settings, Problem) {
  let name = "KUMONREN_S3_URL"
  let url =
    team_input.text(input, name, "S3 address (Enter for bundled storage)", "")
  case url {
    "" -> prefix(input)
    _ -> s3(input, url)
  }
}

pub fn helm(input: Inputs) -> Result(Settings, Problem) {
  use database <- result.try(team_input.secret(
    input,
    "DATABASE_URL",
    "PostgreSQL URL including credentials",
    "",
  ))
  use <- bool.guard(
    !string.starts_with(database, "postgres://")
      && !string.starts_with(database, "postgresql://"),
    Error(Invalid("DATABASE_URL")),
  )
  // No prompt for the address needed only with a database pooler.
  let unattended = team_input.Inputs(..input, interactive: False)
  use direct <- result.try(
    case
      input.get("DATABASE_DIRECT_URL"),
      input.get("DATABASE_DIRECT_URL_FILE")
    {
      None, None -> Ok([])
      _, _ ->
        team_input.secret(unattended, "DATABASE_DIRECT_URL", "", "")
        |> result.map(fn(value) { [#("DATABASE_DIRECT_URL", value)] })
    },
  )
  let url = team_input.text(input, "KUMONREN_S3_URL", "S3 address", "")
  use storage <- result.map(s3(input, url))
  [#("DATABASE_URL", database), ..list.append(storage, direct)]
}

fn s3(input: Inputs, url: String) -> Result(Settings, Problem) {
  let required = fn(name, prompt) {
    team_input.text(input, name, prompt, "") |> team_input.required(name)
  }
  use address <- result.try(team_input.address(url, "KUMONREN_S3_URL", False))
  use <- bool.guard(
    address.path != "" && address.path != "/",
    Error(Invalid("KUMONREN_S3_URL")),
  )
  use region <- result.try(required("KUMONREN_S3_REGION", "S3 region"))
  use bucket <- result.try(required("KUMONREN_S3_BUCKET", "S3 bucket"))
  use scope <- result.try(prefix(input))
  use access <- result.try(team_input.secret(
    input,
    "KUMONREN_S3_ACCESS_KEY",
    "S3 access key ID",
    "",
  ))
  use key <- result.map(team_input.secret(
    input,
    "KUMONREN_S3_SECRET_KEY",
    "S3 secret key",
    "",
  ))
  [
    #("KUMONREN_S3_URL", string.drop_end(url, string.length(address.path))),
    #("KUMONREN_S3_REGION", region),
    #("KUMONREN_S3_BUCKET", bucket),
    #("KUMONREN_S3_ACCESS_KEY", access),
    #("KUMONREN_S3_SECRET_KEY", key),
    ..scope
  ]
}

fn prefix(input: Inputs) -> Result(Settings, Problem) {
  let name = "KUMONREN_S3_PREFIX"
  let value =
    team_input.text(input, name, "S3 directory (Enter for bucket root)", "")
  case value {
    "" -> Ok([])
    _ -> {
      use <- bool.guard(
        !list.all(string.split(value, "/"), fn(segment) {
          segment != ""
          && segment != "."
          && segment != ".."
          && team_input.within(
            segment,
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~",
          )
        }),
        Error(Invalid(name)),
      )
      Ok([#(name, value)])
    }
  }
}
