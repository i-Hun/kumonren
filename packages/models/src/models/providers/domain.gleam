//// Which providers an administrator can add, and how a request reaches one.
//// Pure.

import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri

pub type Kind {
  /// Any server with the format of OpenAI.
  OpenAi
  Anthropic
  Gemini
  Bedrock
  Azure
  Vertex
}

pub const kinds = [
  #("openai", OpenAi),
  #("anthropic", Anthropic),
  #("gemini", Gemini),
  #("bedrock", Bedrock),
  #("azure", Azure),
  #("vertex", Vertex),
]

pub type SignIn {
  Key
  /// The cloud account trusts the place where the model gateway runs. `role` is
  /// a role of AWS to take on; empty is the identity of the gateway itself.
  CloudRole(role: String)
}

/// Where the provider is and who signs in. What a kind does not use is empty.
pub type Settings {
  Settings(
    kind: Kind,
    address: String,
    region: String,
    project: String,
    sign_in: SignIn,
  )
}

/// A model of the provider. The caller owns the names of its settings.
pub type Model {
  Model(name: String, settings: List(#(String, String)))
}

/// The setting that cannot be used. Its value is not told.
pub type Invalid {
  Invalid(field: String)
}

const lower = "abcdefghijklmnopqrstuvwxyz0123456789-"

/// Azure gets a token of the cloud account, so it goes to Azure alone.
const azure_hosts = [
  ".openai.azure.com", ".cognitiveservices.azure.com", ".services.ai.azure.com",
  ".openai.azure.us", ".cognitiveservices.azure.us", ".openai.azure.cn",
  ".cognitiveservices.azure.cn",
]

/// The name stands before the names of the models, as in `work/claude-x`.
pub fn is_name(name: String) -> Bool {
  made_of(name, lower)
  && string.length(name) <= 40
  && !string.starts_with(name, "-")
}

pub fn kind_name(kind: Kind) -> String {
  case kind {
    OpenAi -> "openai"
    Anthropic -> "anthropic"
    Gemini -> "gemini"
    Bedrock -> "bedrock"
    Azure -> "azure"
    Vertex -> "vertex"
  }
}

pub fn check(settings: Settings) -> Result(Nil, Invalid) {
  let Settings(kind:, address:, region:, project:, sign_in:) = settings
  let needs_address = kind == OpenAi || kind == Azure
  let needs_region = kind == Bedrock || kind == Vertex
  use <- wrong(needs_address && address == "", "address")
  // Without one, Anthropic is asked at its own.
  use <- wrong(address != "" && !needs_address && kind != Anthropic, "address")
  use <- wrong(address != "" && !is_address(address, kind), "address")
  // A region and a project become a part of an address.
  use <- wrong(needs_region != { region != "" }, "region")
  use <- wrong(needs_region && !made_of(region, lower), "region")
  use <- wrong({ kind == Vertex } != { project != "" }, "project")
  use <- wrong(kind == Vertex && !made_of(project, lower <> ".:"), "project")
  case kind, sign_in {
    OpenAi, Key | Anthropic, Key | Gemini, Key | Bedrock, Key | Azure, Key ->
      Ok(Nil)
    Bedrock, CloudRole(role:) -> {
      use <- wrong(role != "" && !is_aws_role(role), "role")
      Ok(Nil)
    }
    Azure, CloudRole(role: "") -> {
      use <- wrong(!is_azure(address), "address")
      Ok(Nil)
    }
    Vertex, CloudRole(role: "") -> Ok(Nil)
    Azure, CloudRole(..) | Vertex, CloudRole(..) -> Error(Invalid("role"))
    OpenAi, CloudRole(..)
    | Anthropic, CloudRole(..)
    | Gemini, CloudRole(..)
    | Vertex, Key
    -> Error(Invalid("sign_in"))
  }
}

fn wrong(
  when: Bool,
  field: String,
  next: fn() -> Result(Nil, Invalid),
) -> Result(Nil, Invalid) {
  bool.guard(when, Error(Invalid(field)), next)
}

fn is_address(address: String, kind: Kind) -> Bool {
  case uri.parse(address) {
    Ok(uri.Uri(
      scheme: Some(scheme),
      host: Some(host),
      userinfo: None,
      query: None,
      fragment: None,
      ..,
    )) ->
      host != ""
      && {
        scheme == "https"
        || scheme == "http"
        && { kind == OpenAi || kind == Anthropic }
      }
    _ -> False
  }
}

fn is_azure(address: String) -> Bool {
  let host =
    uri.parse(address)
    |> result.try(fn(address) { option.to_result(address.host, Nil) })
    |> result.unwrap("")
    |> string.lowercase
  list.any(azure_hosts, string.ends_with(host, _))
}

fn is_aws_role(role: String) -> Bool {
  let characters = string.lowercase(role)
  string.starts_with(role, "arn:aws")
  && string.contains(role, ":role/")
  && made_of(characters, lower <> ":/+=,.@_")
}

fn made_of(text: String, characters: String) -> Bool {
  text != ""
  && list.all(string.to_graphemes(text), string.contains(characters, _))
}

/// Whether a stored key may go where `next` says without being typed again: to
/// the same kind at the same address.
pub fn same_place(stored: Settings, next: Settings) -> Bool {
  stored.kind == next.kind && stored.address == next.address
}

/// What the model gateway calls the provider, and what it needs to reach it.
/// The names are those of LiteLLM (deploy/compose/models/litellm.yaml).
pub fn through_gateway(
  settings: Settings,
  key: String,
) -> #(String, List(#(String, Json))) {
  let sent = case settings.sign_in {
    Key -> [#("api_key", key)]
    CloudRole(role: "") -> []
    CloudRole(role:) -> [
      #("aws_role_name", role),
      #("aws_session_name", "kumonren"),
    ]
  }
  let #(name, place) = case settings.kind {
    OpenAi -> #("openai", [#("api_base", settings.address)])
    Anthropic -> #("anthropic", [])
    Gemini -> #("gemini", [])
    Bedrock -> #("bedrock", [#("aws_region_name", settings.region)])
    Azure -> #("azure", [#("api_base", settings.address)])
    Vertex -> #("vertex_ai", [
      #("vertex_project", settings.project),
      #("vertex_location", settings.region),
    ])
  }
  #(
    "kumonren/" <> name <> "/",
    list.map(list.append(place, sent), fn(field) {
      #(field.0, json.string(field.1))
    }),
  )
}
