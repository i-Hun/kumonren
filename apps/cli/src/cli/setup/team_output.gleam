//// Generate reviewable deployment inputs. This module never runs a deployment.

import cli/command.{type Target, Compose, Helm}
import cli/config
import cli/setup/team_input.{type Inputs, type Problem, Invalid, OutputRefused}
import cli/setup/team_settings.{type Settings}
import cli/setup/team_status.{type Status}
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import shellout
import simplifile

pub type Deployment {
  ComposeInputs(registry: String, version: String, mirror: String, port: Int)
  HelmInputs(
    registry: String,
    version: String,
    secret_name: String,
    infrastructure: Settings,
  )
}

const lowercase = "abcdefghijklmnopqrstuvwxyz"

const digits = "0123456789"

pub fn deployment(
  input: Inputs,
  target: Target,
) -> Result(Deployment, Problem) {
  let read = fn(name, prompt, default) {
    team_input.text(input, name, prompt, default)
  }
  let mirror =
    read(
      "KUMONREN_IMAGE_MIRROR",
      "Optional registry mirror prefix (Enter for none)",
      "",
    )
  use <- bool.guard(
    mirror != "" && !registry_prefix(mirror),
    Error(Invalid("KUMONREN_IMAGE_MIRROR")),
  )
  let default_registry = case mirror {
    "" -> "ghcr.io/i-hun"
    other -> other <> "/ghcr.io/i-hun"
  }
  let registry =
    read(
      "KUMONREN_REGISTRY",
      "Registry and repository prefix for Kumonren images",
      default_registry,
    )
  use <- bool.guard(
    !registry_prefix(registry),
    Error(Invalid("KUMONREN_REGISTRY")),
  )
  let version = read("KUMONREN_VERSION", "Kumonren image tag", "")
  use <- bool.guard(
    version == ""
      || string.length(version) > 128
      || string.starts_with(version, "-")
      || string.starts_with(version, ".")
      || !team_input.within(
      version,
      lowercase <> string.uppercase(lowercase) <> digits <> "_.-",
    ),
    Error(Invalid("KUMONREN_VERSION")),
  )
  case target {
    Compose -> {
      use port <- result.map(team_input.number(
        input,
        "KUMONREN_PORT",
        "Local port for the HTTPS proxy to reach the hub [4000]",
        "4000",
        65_535,
      ))
      ComposeInputs(registry:, version:, mirror:, port:)
    }
    Helm -> {
      let secret =
        read(
          "KUMONREN_SETUP_SECRET_NAME",
          "Name of the release Secret [kumonren]",
          "kumonren",
        )
      let stem = string.split(secret, "-")
      use <- bool.guard(
        secret == ""
          || string.length(secret) > 63
          || !list.all(stem, fn(part) {
          part != "" && team_input.within(part, lowercase <> digits)
        }),
        Error(Invalid("KUMONREN_SETUP_SECRET_NAME")),
      )
      use infrastructure <- result.map(infrastructure(input))
      HelmInputs(registry:, version:, secret_name: secret, infrastructure:)
    }
  }
}

fn registry_prefix(value: String) -> Bool {
  case string.split(value, "/") {
    [host, ..path] ->
      {
        host == "localhost"
        || string.contains(host, ".")
        || string.contains(host, ":")
      }
      && team_input.within(host, lowercase <> digits <> ".-:")
      && list.all(path, fn(part) {
        part != ""
        && part != "."
        && part != ".."
        && team_input.within(part, lowercase <> digits <> "._-")
      })
    _ -> False
  }
}

fn infrastructure(input: Inputs) -> Result(Settings, Problem) {
  let secret = fn(name, prompt, default) {
    team_input.secret(input, name, prompt, default)
  }
  let required = fn(name, prompt) {
    team_input.text(input, name, prompt, "") |> team_input.required(name)
  }
  use database <- result.try(secret(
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
  use url <- result.try(required("KUMONREN_S3_URL", "S3 address"))
  use address <- result.try(team_input.address(url, "KUMONREN_S3_URL", False))
  use <- bool.guard(
    address.path != "" && address.path != "/",
    Error(Invalid("KUMONREN_S3_URL")),
  )
  use region <- result.try(required("KUMONREN_S3_REGION", "S3 region"))
  use bucket <- result.try(required("KUMONREN_S3_BUCKET", "S3 bucket"))
  use access <- result.try(secret(
    "KUMONREN_S3_ACCESS_KEY",
    "S3 access key ID",
    "",
  ))
  use key <- result.map(secret("KUMONREN_S3_SECRET_KEY", "S3 secret key", ""))
  [
    #("DATABASE_URL", database),
    #("KUMONREN_S3_URL", url),
    #("KUMONREN_S3_REGION", region),
    #("KUMONREN_S3_BUCKET", bucket),
    #("KUMONREN_S3_ACCESS_KEY", access),
    #("KUMONREN_S3_SECRET_KEY", key),
    ..direct
  ]
}

pub fn absolute(directory: String) -> Result(String, Problem) {
  case string.starts_with(directory, "/") {
    True -> Ok(config.without_slash(directory))
    False -> {
      use cwd <- result.map(
        simplifile.current_directory() |> result.replace_error(OutputRefused),
      )
      config.without_slash(cwd <> "/" <> directory)
    }
  }
}

pub fn write(
  path: String,
  target: Deployment,
  company: Settings,
  model: Settings,
  chat: Settings,
  secrets: Settings,
  ca: Option(String),
  status: Status,
) -> Result(Nil, Problem) {
  use <- bool.guard(
    path == "" || !team_input.single_line(path),
    Error(OutputRefused),
  )
  // A fresh directory only. mkdir never follows an existing last-component
  // symlink, and the directory is private before its first file is opened.
  use _ <- result.try(
    shellout.command("mkdir", ["-m", "700", "--", path], ".", [])
    |> result.replace_error(OutputRefused),
  )
  let secrets = [
    #("KUMONREN_TOKEN", random()),
    #("KUMONREN_ENGINE_TOKEN", random()),
    #("KUMONREN_TURN_KEY", random()),
    #("KUMONREN_GRANT_SECRET", random()),
    ..secrets
  ]
  let skipped = string.join(status.skipped, ",")
  let inputs = case target {
    ComposeInputs(registry:, version:, mirror:, port:) -> {
      let ca_settings = case ca {
        Some(_) -> [#("KUMONREN_CA_FILE", path <> "/ca.pem")]
        None -> []
      }
      let settings =
        list.flatten([
          company,
          model,
          chat,
          secrets,
          ca_settings,
          [
            #("KUMONREN_TEAM_SETUP", skipped),
            #("KUMONREN_REGISTRY", registry),
            #("KUMONREN_VERSION", version),
            #("KUMONREN_IMAGE_MIRROR", mirror),
            #("KUMONREN_PORT", int.to_string(port)),
            #("POSTGRES_PASSWORD", random()),
            #("KUMONREN_GARAGE_KEY", random()),
            #("LAUNCHER_TOKEN", random()),
            #("KUMONREN_MCP_SECRET", random()),
            #("KUMONREN_MCP_SESSION_KEY", random()),
          ],
        ])
      let env = string.concat(list.map(settings, dotenv))
      case ca {
        Some(pem) -> [#("ca.pem", pem), #("compose.env", env)]
        None -> [#("compose.env", env)]
      }
    }
    HelmInputs(registry:, version:, secret_name:, infrastructure:) -> {
      let ca_name = case ca {
        Some(_) -> string.slice(secret_name, 0, 60) <> "-ca"
        None -> ""
      }
      let values =
        values(registry, version, secret_name, ca_name, company, skipped)
      let secret =
        kube_resource(
          "Secret",
          secret_name,
          "stringData",
          list.flatten([model, chat, secrets, infrastructure]),
        )
      let files = [#("values.json", values), #("secret.json", secret)]
      case ca {
        Some(pem) -> [
          #(
            "ca.json",
            kube_resource("ConfigMap", ca_name, "data", [#("ca.crt", pem)]),
          ),
          ..files
        ]
        None -> files
      }
    }
  }
  list.try_each(inputs, fn(file) { private_file(path <> "/" <> file.0, file.1) })
  |> result.try(fn(_) {
    private_file(path <> "/status.json", team_status.encode(status))
  })
}

fn dotenv(setting: #(String, String)) -> String {
  let value =
    setting.1
    |> string.replace("\\", "\\\\")
    |> string.replace("\"", "\\\"")
    |> string.replace("$", "$$")
  setting.0 <> "=\"" <> value <> "\"\n"
}

fn private_file(path: String, text: String) -> Result(Nil, Problem) {
  // The enclosing directory already excludes every other user; give even
  // empty files private permissions before putting anything into them.
  use Nil <- result.try(
    simplifile.write(path, "") |> result.replace_error(OutputRefused),
  )
  use Nil <- result.try(
    simplifile.set_permissions_octal(path, 0o600)
    |> result.replace_error(OutputRefused),
  )
  simplifile.write(path, text) |> result.replace_error(OutputRefused)
}

fn random() -> String {
  crypto.strong_random_bytes(32) |> bit_array.base16_encode |> string.lowercase
}

fn kube_resource(
  kind: String,
  name: String,
  field: String,
  settings: Settings,
) -> String {
  json.object([
    #("apiVersion", json.string("v1")),
    #("kind", json.string(kind)),
    #("metadata", strings([#("name", name)])),
    #(field, strings(settings)),
  ])
  |> json.to_string
}

fn strings(settings: Settings) -> Json {
  json.object(
    list.map(settings, fn(setting) { #(setting.0, json.string(setting.1)) }),
  )
}

fn values(
  registry: String,
  version: String,
  secret: String,
  ca: String,
  company: Settings,
  skipped: String,
) -> String {
  let get = fn(name) { list.key_find(company, name) |> result.unwrap("") }
  let sign_in =
    json.object([
      #("issuer", json.string(get("KUMONREN_OIDC_ISSUER"))),
      #("publicUrl", json.string(get("KUMONREN_PUBLIC_URL"))),
      #("clientId", json.string(get("KUMONREN_OIDC_CLIENT_ID"))),
      #("callbackPath", json.string(get("KUMONREN_OIDC_CALLBACK_PATH"))),
      #("admission", json.string(get("KUMONREN_ADMISSION"))),
      #("firstAdministrator", json.string(get("KUMONREN_FIRST_ADMINISTRATOR"))),
      #(
        "firstAdministratorEmail",
        json.string(get("KUMONREN_FIRST_ADMINISTRATOR_EMAIL")),
      ),
      #(
        "scopes",
        json.array(
          string.split(get("KUMONREN_OIDC_SCOPES"), " ")
            |> list.filter(fn(scope) { scope != "" }),
          json.string,
        ),
      ),
    ])
  let images =
    strings(
      list.map(["hub", "engine", "migrate"], fn(part) {
        #(part, registry <> "/kumonren-" <> part <> ":" <> version)
      }),
    )
  json.object([
    #("secret", json.string(secret)),
    #("images", images),
    #(
      "hub",
      json.object([
        #("teamSetup", json.string(skipped)),
        #("signIn", sign_in),
        #("extraCertificates", json.string(ca)),
      ]),
    ),
  ])
  |> json.to_string
}
