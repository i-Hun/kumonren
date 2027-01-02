//// The providers of models that an administrator keeps in the web UI, beside
//// those of the configuration. The hub itself asks OpenAI, Anthropic and any
//// server with the format of OpenAI. The model gateway speaks to the others and
//// signs in, with the key that the hub sends along or with a role of a cloud
//// account.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import models/complete/format
import models/complete/openai
import models/domain as models_domain
import models/outbound
import models/ports
import models/providers/domain
import models/providers/own
import models/providers/postgres
import pog
import storage

pub type Kind =
  domain.Kind

pub const kinds = domain.kinds

pub const openai = domain.OpenAi

pub const kind_name = domain.kind_name

pub const anthropic = domain.Anthropic

/// How a provider is asked: chat completions, or a format of its own.
pub type Format =
  format.Format

/// The Messages API of Anthropic.
pub const messages = format.Messages

pub const named_format = format.named

pub const has_own_format = format.is_native

/// The server at this address, asked in this format. `plan` names the models of
/// chat completions that a plan of a person pays. An error names the argument
/// that cannot be used.
pub fn at(
  url url: String,
  format format: Format,
  key key: String,
  timeout_ms timeout_ms: Int,
  effort effort: String,
  plan plan: List(String),
) -> Result(ports.Provider, Invalid) {
  format.provider(format, url:, key:, timeout_ms:, effort:, plan:)
  |> result.map_error(fn(invalid) { domain.Invalid(outbound.field(invalid)) })
}

pub type SignIn =
  domain.SignIn

pub const key = domain.Key

pub const cloud_role = domain.CloudRole

/// The role of the sign-in, `None` for a key.
pub fn role(sign_in: SignIn) -> Option(String) {
  case sign_in {
    domain.Key -> None
    domain.CloudRole(role:) -> Some(role)
  }
}

pub type Settings =
  domain.Settings

/// Kind, address, region, project and sign-in.
pub const settings = domain.Settings

pub type Model =
  domain.Model

/// Name and settings.
pub const model = domain.Model

pub type Invalid =
  domain.Invalid

pub const is_name = domain.is_name

/// Whether a model at this address is on a computer or network of one's own.
pub const own_endpoint = own.endpoint

pub const check = domain.check

pub const same_place = domain.same_place

pub type Stored =
  postgres.Stored

/// Name, settings, sealed key, models and revision.
pub const stored = postgres.Stored

pub fn with_key(stored: Stored, sealed_key: BitArray) -> Stored {
  postgres.Stored(..stored, sealed_key:)
}

pub const all = postgres.all

/// Adds a provider without a revision and changes that revision of one. Gives
/// the new revision, or `None` when somebody else was first.
pub fn save(
  database: pog.Connection,
  stored: Stored,
  revision revision: Option(Int),
) -> Result(Option(Int), storage.Failure) {
  postgres.save(database, stored, revision:)
}

pub const remove = postgres.remove

/// Whether the key was still the one of `before`.
pub fn replace_key(
  database: pog.Connection,
  before before: Stored,
  sealed_key sealed_key: BitArray,
) -> Result(Bool, storage.Failure) {
  postgres.replace_key(database, before:, sealed_key:)
}

/// The model gateway of the installation, with LiteLLM behind it.
pub type Gateway {
  Gateway(url: String, key: String)
}

/// Why there is no way to the provider.
pub type NoWay {
  /// Only the model gateway speaks its format or has the cloud role.
  NoGateway
  /// The name of what cannot be used.
  Unusable(field: String)
}

/// The names of its models that people see and choose.
pub fn route_name(provider: String, model: String) -> String {
  provider <> "/" <> model
}

/// Sends to this provider. The hub itself asks one with a format of its own.
/// Without a gateway it also asks a server with chat completions. A route is
/// named by `route_name`, and an answer of the model that was asked has the same
/// name.
pub fn provider(
  name name: String,
  settings settings: Settings,
  key key: String,
  gateway gateway: Option(Gateway),
  timeout_ms timeout_ms: Int,
  effort effort: String,
) -> Result(ports.Provider, NoWay) {
  let keyed = settings.sign_in == domain.Key
  use <- bool.guard(keyed && !outbound.is_token(key), Error(Unusable("key")))
  let direct = fn(address, format) {
    format.provider(format, url: address, key:, timeout_ms:, effort:, plan: [])
    |> result.map(fn(server) { #("", server) })
    |> result.map_error(unusable)
  }
  let through_gateway = fn() {
    use Gateway(url:, key: bearer) <- result.try(option.to_result(
      gateway,
      NoGateway,
    ))
    let #(prefix, fields) = domain.through_gateway(settings, key)
    openai.endpoint(url:, key: bearer, timeout_ms:, effort:, plan: [])
    |> result.map(fn(endpoint) {
      #(prefix, openai.provider(openai.with_fields(endpoint, fields)))
    })
    |> result.map_error(unusable)
  }
  use #(prefix, server) <- result.map(case settings.kind {
    domain.Anthropic ->
      case settings.address {
        "" -> direct(anthropic_address, format.Messages)
        address -> direct(address, format.Messages)
      }
    domain.OpenAi -> {
      let format = format.of_address(settings.address)
      case format.is_native(format) || gateway == None {
        True -> direct(settings.address, format)
        False -> through_gateway()
      }
    }
    domain.Gemini | domain.Bedrock | domain.Azure | domain.Vertex ->
      through_gateway()
  })
  let asked = fn(route) {
    prefix <> string.drop_start(route, string.length(name) + 1)
  }
  ports.Provider(send: fn(request) {
    let route = asked(request.route)
    use answer <- result.map(server.send(ports.Request(..request, route:)))
    case answer.model == route {
      True -> models_domain.Answer(..answer, model: request.route)
      False -> answer
    }
  })
}

const anthropic_address = "https://api.anthropic.com/v1"

fn unusable(invalid: outbound.Invalid) -> NoWay {
  case outbound.field(invalid) {
    "url" -> Unusable("address")
    field -> Unusable(field)
  }
}
