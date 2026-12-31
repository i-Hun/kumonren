//// The models of the providers that an administrator keeps in the web UI. They
//// stand beside the models of the configuration and hold from the next request
//// on, in every hub.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company
import hub/context.{type Context, Context}
import hub/guard
import hub/mcp/settings as mcp_settings
import hub/model_intake
import hub/model_setting
import hub/reply
import mcp_hub
import mcp_vault
import model_providers.{type Stored}
import models
import storage
import wisp.{type Response}

/// A key is sealed as that of nobody, bound to the name of the provider.
const sealed_for = "model-provider"

/// The names in the API, the settings that the hub has checked them by, and
/// what holds without a value. Prices and sizes have none.
pub const numbers = [
  #("context_tokens", "KUMONREN_CONTEXT_TOKENS", ""),
  #("max_output_tokens", "KUMONREN_MAX_OUTPUT_TOKENS", ""),
  #("input_price", "KUMONREN_INPUT_PRICE", ""),
  #("output_price", "KUMONREN_OUTPUT_PRICE", ""),
  #("cached_input_price", "KUMONREN_CACHED_INPUT_PRICE", ""),
  #("cache_write_price", "KUMONREN_CACHE_WRITE_PRICE", ""),
  #("image_tokens", "KUMONREN_MODEL_IMAGE_TOKENS", ""),
  #("timeout_seconds", "KUMONREN_MODEL_TIMEOUT_SECONDS", "180"),
  #("turn_limit_micro", "KUMONREN_TURN_LIMIT_MICRO", "2000000"),
  #("turn_request_limit", "KUMONREN_TURN_REQUEST_LIMIT", "40"),
]

pub const words = [
  #("profile", "KUMONREN_MODEL_PROFILE", "guided"),
  #("prompt_cache", "KUMONREN_PROMPT_CACHE", ""),
  #("reasoning_effort", "KUMONREN_REASONING_EFFORT", ""),
]

/// Why a provider serves no models now.
pub type NotServed {
  /// The secret of the vault is missing, or another one sealed the key.
  KeyClosed
  /// Only the model gateway can reach it, and there is none.
  NoGateway
  /// The setting that cannot be used, by its name in the API.
  Unusable(field: String)
}

/// The model gateway with LiteLLM behind it, if the installation runs it. The
/// key of the hub for it is that of the first model.
pub fn gateway(context: Context) -> Option(model_providers.Gateway) {
  let get = context.installation.setting
  case get("KUMONREN_MODEL_GATEWAY_URL"), get("KUMONREN_MODEL_KEY") {
    Some(url), Some(key) if url != "" ->
      Some(model_providers.Gateway(url:, key:))
    _, _ -> None
  }
}

pub fn vault(context: Context) -> Option(mcp_hub.Vault) {
  option.lazy_or(context.review_vault, fn() {
    mcp_settings.vault(context.installation.setting) |> option.from_result
  })
}

/// The provider with this key.
pub fn seal(
  vault: mcp_hub.Vault,
  stored: Stored,
  key: String,
) -> Result(Stored, NotServed) {
  mcp_vault.seal_site_password(vault, sealed_for, stored.name, key)
  |> result.map(model_providers.with_key(stored, _))
  |> result.replace_error(KeyClosed)
}

/// The same key under the secret of now, `None` when it already is.
pub fn sealed_again(
  vault: mcp_hub.Vault,
  stored: Stored,
) -> Result(Option(Stored), NotServed) {
  let current =
    stored.sealed_key == <<>>
    || mcp_vault.site_password_is_current(
      vault,
      sealed_for,
      stored.name,
      stored.sealed_key,
    )
  case current {
    True -> Ok(None)
    False ->
      mcp_vault.open_site_password(
        vault,
        sealed_for,
        stored.name,
        stored.sealed_key,
      )
      |> result.replace_error(KeyClosed)
      |> result.try(seal(vault, stored, _))
      |> result.map(Some)
  }
}

/// The key of a provider, empty when a cloud role signs in.
pub fn key(context: Context, stored: Stored) -> Result(String, NotServed) {
  case stored.sealed_key {
    <<>> -> Ok("")
    sealed -> {
      use vault <- result.try(vault(context) |> option.to_result(KeyClosed))
      mcp_vault.open_site_password(vault, sealed_for, stored.name, sealed)
      |> result.replace_error(KeyClosed)
    }
  }
}

/// The models with this key, checked like those of the configuration.
pub fn models(
  context: Context,
  stored: Stored,
  key: String,
) -> Result(List(model_setting.Model), NotServed) {
  let gateway = gateway(context)
  list.try_map(stored.models, one_model(gateway, stored, _, key))
}

fn one_model(
  gateway: Option(model_providers.Gateway),
  stored: Stored,
  model: model_providers.Model,
  key: String,
) -> Result(model_setting.Model, NotServed) {
  let name = model_providers.route_name(stored.name, model.name)
  let settings = list.append(numbers, words)
  let value = fn(field, default) {
    list.key_find(model.settings, field) |> result.unwrap(default)
  }
  let get = fn(wanted) {
    case wanted {
      "KUMONREN_MODEL" -> Some(name)
      "KUMONREN_PRICE_VERSION" ->
        // Other prices are another version of them.
        ["input_price", "output_price", "cached_input_price"]
        |> list.append(["cache_write_price", "max_output_tokens"])
        |> list.map(value(_, "0"))
        |> string.join("-")
        |> string.append("web-", _)
        |> Some
      _ ->
        list.find(settings, fn(setting) { setting.1 == wanted })
        |> result.map(fn(setting) { value(setting.0, setting.2) })
        |> option.from_result
    }
  }
  let field = fn(problem) {
    let name = case problem {
      company.Missing(name:) | company.Invalid(name:) | company.Served(name:) ->
        name
    }
    list.find(settings, fn(setting) { setting.1 == name })
    |> result.map(fn(setting) { setting.0 })
    |> result.unwrap("model")
  }
  // The way to the provider is known to work before the model is read.
  use provider <- result.try(provider(
    gateway,
    stored,
    key,
    value("timeout_seconds", "180"),
    value("reasoning_effort", ""),
  ))
  let endpoint = "web/" <> stored.name <> "/" <> stored.settings.address
  use model <- result.try(
    model_setting.read_with(get, fn(_) { Ok(#(provider, endpoint, endpoint)) })
    |> result.map_error(fn(problem) { Unusable(field(problem)) }),
  )
  // The budget was checked for the first model; a turn has to fit one request.
  model_setting.limits(model, "", model.turn_limit_micro)
  |> result.replace(model)
  |> result.replace_error(Unusable("turn_limit_micro"))
}

fn provider(
  gateway: Option(model_providers.Gateway),
  stored: Stored,
  key: String,
  timeout_seconds: String,
  effort: String,
) -> Result(models.Provider, NotServed) {
  use seconds <- result.try(
    int.parse(timeout_seconds)
    |> result.replace_error(Unusable("timeout_seconds")),
  )
  model_providers.provider(
    name: stored.name,
    settings: stored.settings,
    key:,
    gateway:,
    timeout_ms: seconds * 1000,
    effort:,
  )
  |> result.map_error(fn(no_way) {
    case no_way {
      model_providers.NoGateway -> NoGateway
      model_providers.Unusable("timeout_ms") -> Unusable("timeout_seconds")
      model_providers.Unusable("effort") -> Unusable("reasoning_effort")
      model_providers.Unusable(field:) -> Unusable(field)
    }
  })
}

/// The context with the models of all providers that can be served now. The list
/// in the web UI says why another one is not. A model of the configuration keeps
/// its name.
pub fn added(context: Context) -> Result(Context, storage.Failure) {
  use stored <- result.map(context.kept_providers())
  let configured = model_setting.names(context.model, context.additional_models)
  let found =
    list.flat_map(stored, fn(stored) {
      key(context, stored)
      |> result.try(models(context, stored, _))
      |> result.unwrap([])
    })
    |> list.filter(fn(model) { !list.contains(configured, model.model) })
  case found {
    [] -> context
    _ -> {
      let additional_models = list.append(context.additional_models, found)
      let available = model_setting.names(context.model, additional_models)
      let accept =
        model_intake.accepting(context.database, context.model, available)
      Context(
        ..context,
        additional_models:,
        accept_with_choice: accept,
        accept_message: fn(id, key, text, sandbox) {
          accept(id, key, text, sandbox, model_intake.unchosen)
        },
      )
    }
  }
}

/// Serves one request with them.
pub fn serving(context: Context, next: fn(Context) -> Response) -> Response {
  case added(context) {
    Ok(context) -> next(context)
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(detail)) | Error(storage.Defect(detail)) ->
      reply.defect("model providers: " <> detail)
  }
}

/// One pass of a poller with them. A list that was not read costs the pass, or
/// work with one of these models would fail for good.
pub fn pass(context: Context, failed: String, work: fn(Context) -> Nil) -> Nil {
  use <- guard.run(failed)
  case added(context) {
    Ok(context) -> work(context)
    Error(failure) ->
      wisp.log_warning(
        failed <> ": model providers: " <> string.inspect(failure),
      )
  }
}
