//// The company settings shared by the two deployment targets.

import cli/command.{type Wizard}
import cli/config
import cli/setup/ask
import cli/setup/model_catalog
import cli/setup/team_input.{type Inputs, type Problem, Invalid, Missing}
import cli/setup/team_probe
import ffi
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

pub type Settings =
  List(#(String, String))

pub type Company {
  Company(
    url: String,
    issuer: String,
    callback: String,
    settings: Settings,
    secrets: Settings,
  )
}

pub type Model {
  Model(url: String, key: String, settings: Settings)
}

const callback_name = "KUMONREN_OIDC_CALLBACK_PATH"

const url_name = "KUMONREN_PUBLIC_URL"

const issuer_name = "KUMONREN_OIDC_ISSUER"

const client_name = "KUMONREN_OIDC_CLIENT_ID"

const model_name = "KUMONREN_MODEL"

const key_name = "KUMONREN_MODEL_KEY"

const letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"

const digits = "0123456789"

pub fn company(input: Inputs) -> Result(Company, Problem) {
  let read = fn(name, prompt, default) {
    team_input.text(input, name, prompt, default)
  }
  let url = config.without_slash(read(url_name, "Public HTTPS address", ""))
  use public <- result.try(team_input.address(url, url_name, True))
  use <- bool.guard(public.path != "", Error(Invalid(url_name)))
  let issuer = read(issuer_name, "OpenID Connect issuer (HTTPS)", "")
  use _ <- result.try(team_input.address(issuer, issuer_name, True))
  use client <- result.try(team_input.required(
    read(client_name, "Confidential OIDC client ID", ""),
    client_name,
  ))
  use <- bool.guard(
    !team_input.within(client, letters <> digits <> "._:/@-+~"),
    Error(Invalid(client_name)),
  )
  let callback =
    read(callback_name, "Callback path [/auth/callback]", "/auth/callback")
  use <- bool.guard(!callback_path(callback), Error(Invalid(callback_name)))
  input.terminal.say(
    "Register this exact HTTPS redirect with the provider: " <> url <> callback,
  )
  use client_secret <- result.try(team_input.secret(
    input,
    "KUMONREN_OIDC_CLIENT_SECRET",
    "OIDC client secret",
    "",
  ))
  use admin <- result.try(administrator(input))
  use admission <- result.try(
    team_input.selection(
      input,
      "KUMONREN_ADMISSION",
      "Admission (approval or everybody) [approval]",
      "approval",
      ["approval", "everybody"],
    ),
  )
  let scopes =
    input.get("KUMONREN_OIDC_SCOPES")
    |> option.unwrap("")
    |> string.split(" ")
    |> list.filter(fn(scope) { scope != "" })
  let scopes = case admin.0 {
    "KUMONREN_FIRST_ADMINISTRATOR_EMAIL" -> list.unique(["email", ..scopes])
    _ -> scopes
  }
  use <- bool.guard(
    !list.all(scopes, fn(scope) {
      team_input.within(scope, letters <> digits <> "._:/-~")
    }),
    Error(Invalid("KUMONREN_OIDC_SCOPES")),
  )
  Ok(
    Company(
      url:,
      issuer:,
      callback:,
      settings: [
        #(url_name, url),
        #(issuer_name, issuer),
        #(client_name, client),
        #(callback_name, callback),
        #("KUMONREN_ADMISSION", admission),
        #("KUMONREN_OIDC_SCOPES", string.join(scopes, " ")),
        admin,
      ],
      secrets: [#("KUMONREN_OIDC_CLIENT_SECRET", client_secret)],
    ),
  )
}

fn callback_path(value: String) -> Bool {
  let parts = string.split(value, "/")
  let segments = case string.ends_with(value, "/") {
    True -> list.take(parts, list.length(parts) - 1)
    False -> parts
  }
  case segments {
    ["", first, ..rest] ->
      !list.contains(
        [
          "api",
          "app",
          "v1",
          "internal",
          "login",
          "connections",
          "session",
          "teams",
          "hooks",
          "scim",
          "webhooks",
          ".well-known",
          "healthz",
          "mcp",
          "background",
          "mattermost",
        ],
        first,
      )
      && list.all([first, ..rest], fn(segment) {
        segment != ""
        && segment != "."
        && segment != ".."
        && team_input.within(segment, letters <> digits <> "-._~")
      })
    _ -> False
  }
}

fn administrator(input: Inputs) -> Result(#(String, String), Problem) {
  let subject_name = "KUMONREN_FIRST_ADMINISTRATOR"
  let email_name = subject_name <> "_EMAIL"
  use #(name, value) <- result.try(
    case input.get(subject_name), input.get(email_name) {
      Some(_), Some(_) ->
        Error(Invalid(
          "first administrator (choose either subject or verified email)",
        ))
      Some(subject), None -> Ok(#(subject_name, subject))
      None, Some(email) -> Ok(#(email_name, email))
      None, None if input.interactive -> {
        use kind <- result.map(
          team_input.selection(
            input,
            "KUMONREN_SETUP_ADMIN_BY",
            "Identify first administrator by email or subject from an actual sign-in [email]",
            "email",
            ["email", "subject"],
          ),
        )
        case kind {
          "email" -> #(
            email_name,
            team_input.text(
              input,
              email_name,
              "Administrator's verified email address",
              "",
            ),
          )
          _ -> #(
            subject_name,
            team_input.text(
              input,
              subject_name,
              "Administrator's exact subject (sub) from this client at the provider",
              "",
            ),
          )
        }
      }
      None, None -> Error(Missing(subject_name <> " or " <> email_name))
    },
  )
  use value <- result.try(team_input.required(value, name))
  let valid = case name == email_name {
    False -> string.trim(value) == value
    True ->
      case string.split(value, "@") {
        [user, host] ->
          user != ""
          && host != ""
          && !string.contains(value, " ")
          && !string.contains(value, "\t")
        _ -> False
      }
  }
  use <- bool.guard(!valid, Error(Invalid(name)))
  Ok(#(name, value))
}

pub fn model(input: Inputs, wizard: Wizard) -> Result(Model, Problem) {
  let url_name = "KUMONREN_MODEL_URL"
  let url =
    option.lazy_unwrap(wizard.url, fn() {
      team_input.text(
        input,
        url_name,
        "OpenAI-compatible model base URL (up to /v1)",
        "",
      )
    })
    |> config.without_slash
  use endpoint <- result.try(team_input.address(url, url_name, False))
  use key <- result.try(team_input.secret(
    input,
    key_name,
    "Model API key (Enter for an endpoint that needs none)",
    "none",
  ))
  use <- bool.guard(
    !list.all(string.to_utf_codepoints(key), fn(point) {
      let code = string.utf_codepoint_to_int(point)
      code > 32 && code < 127
    }),
    Error(Invalid(key_name)),
  )
  use <- bool.guard(
    key != "none" && endpoint.scheme != Some("https"),
    Error(Invalid("KUMONREN_MODEL_URL (HTTPS required with a model secret)")),
  )
  use limits <- result.try(limits(input))
  use profile <- result.try(
    team_input.selection(
      input,
      "KUMONREN_MODEL_PROFILE",
      "Model profile (guided or free) [guided]",
      "guided",
      ["guided", "free"],
    ),
  )
  use timeout <- result.map(team_input.number(
    input,
    "KUMONREN_MODEL_TIMEOUT_SECONDS",
    "Model timeout seconds, for a whole answer [180]",
    "180",
    600,
  ))
  Model(url:, key:, settings: [
    #(url_name, url),
    #("KUMONREN_MODEL_PROFILE", profile),
    #("KUMONREN_MODEL_TIMEOUT_SECONDS", int.to_string(timeout)),
    #("KUMONREN_PRICE_VERSION", "1"),
    ..limits
  ])
}

pub fn check_model(
  input: Inputs,
  wizard: Wizard,
  model: Model,
  trust: ffi.Authorities,
) -> Result(Settings, Problem) {
  let headers = ask.headers(command.Compatible, Some(model.key))
  use name <- result.try(case option.or(wizard.model, input.get(model_name)) {
    Some(name) -> Ok(name)
    None -> {
      let names =
        model_catalog.discover(trust, model.url, headers)
        |> result.unwrap([])
        |> list.filter(valid_model)
      case input.interactive, names {
        True, _ -> Ok(ask.pick(input.terminal, names))
        False, [name] -> Ok(name)
        False, _ ->
          Error(Missing(
            model_name <> " (required unless the gateway lists one model)",
          ))
      }
    }
  })
  use <- bool.guard(!valid_model(name), Error(Invalid(model_name)))
  input.terminal.say("Asking the model for a short answer...")
  use Nil <- result.map(team_probe.model(trust, model.url, name, headers))
  [#(model_name, name), ..model.settings]
}

fn valid_model(name: String) -> Bool {
  name != ""
  && name != "connect-a-model"
  && string.length(name) <= 128
  && team_input.within(name, letters <> digits <> "-_.:/")
}

fn limits(input: Inputs) -> Result(Settings, Problem) {
  let max_money = 9_007_199_254_740_991
  let get = fn(name, prompt, default, max) {
    team_input.number(input, name, prompt, default, max)
  }
  let input_name = "KUMONREN_INPUT_PRICE"
  let output_name = "KUMONREN_OUTPUT_PRICE"
  let budget_name = "KUMONREN_BUDGET_MICRO"
  let turn_name = "KUMONREN_TURN_LIMIT_MICRO"
  let requests_name = "KUMONREN_TURN_REQUEST_LIMIT"
  let context_name = "KUMONREN_CONTEXT_TOKENS"
  let tokens_name = "KUMONREN_MAX_OUTPUT_TOKENS"
  use input_price <- result.try(get(
    input_name,
    "Input price in microdollars per million tokens",
    "",
    max_money,
  ))
  use output_price <- result.try(get(
    output_name,
    "Output price in microdollars per million tokens",
    "",
    max_money,
  ))
  use context <- result.try(get(
    context_name,
    "Context tokens [32000]",
    "32000",
    450_000,
  ))
  use tokens <- result.try(get(
    tokens_name,
    "Maximum output tokens [1000]",
    "1000",
    450_000,
  ))
  use <- bool.guard(
    context - tokens < 8192,
    Error(Invalid(context_name <> " (leave at least 8192 input tokens)")),
  )
  use budget <- result.try(get(
    budget_name,
    "Budget in microdollars",
    "",
    max_money,
  ))
  use turn <- result.try(team_input.optional_number(
    input,
    turn_name,
    "Limit per turn in microdollars [none]",
    max_money,
  ))
  use requests <- result.try(get(
    requests_name,
    "Model requests per turn [1000]",
    "1000",
    max_money,
  ))
  // The hub reserves up to max output plus its 1024-token chat template even for an empty input.
  let minimum =
    { input_price * 1024 + output_price * tokens + 999_999 } / 1_000_000
  use <- bool.guard(
    budget < minimum,
    Error(Invalid(budget_name <> " (cannot pay for one request)")),
  )
  use <- bool.guard(
    list.any(turn, fn(limit) { limit.1 < minimum }),
    Error(Invalid(turn_name <> " (cannot pay for one request)")),
  )
  Ok(
    list.map(
      [
        #(input_name, input_price),
        #(output_name, output_price),
        #(budget_name, budget),
        #(requests_name, requests),
        #(context_name, context),
        #(tokens_name, tokens),
        ..turn
      ],
      fn(setting) { #(setting.0, int.to_string(setting.1)) },
    ),
  )
}
