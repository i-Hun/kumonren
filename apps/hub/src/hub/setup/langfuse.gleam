//// Checks or disables a Langfuse destination before saving its settings.

import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/collector
import hub/config
import hub/langfuse_settings
import hub/setup/environment
import hub/setup/flow.{type Setup}
import secret_store

pub type Draft {
  Draft(url: String, public_key: String, secret_key: String)
}

pub type Failure {
  Invalid(name: String)
  DestinationConflict
  CheckFailed(collector.SendFailure)
  SetupChanged
  NotNow
}

/// The request always supplies both keys. The saved settings are exactly the
/// ones checked, provided no other save changed the installation in between.
pub fn save(setup: Setup, draft: Draft) -> Result(#(Int, String), Failure) {
  use #(stored, get) <- result.try(
    flow.read(setup) |> result.replace_error(NotNow),
  )
  let values = settings(draft)
  use found <- result.try(
    config.read(environment.over(dict.from_list(values), get))
    |> result.map_error(invalid),
  )
  case config.langfuse_destination(found) {
    Some(destination) -> {
      use trace_id <- result.try(
        setup.probe_langfuse(destination) |> result.map_error(CheckFailed),
      )
      let #(url, public_key, secret_key) =
        langfuse_settings.credentials(destination)
      use revision <- result.map(store(
        setup,
        stored.revision,
        settings(Draft(url:, public_key:, secret_key:)),
      ))
      #(revision, trace_id)
    }
    None -> Error(Invalid(langfuse_settings.url_name))
  }
}

/// Explicit blank settings also override an environment-only installation.
pub fn disable(setup: Setup) -> Result(Int, Failure) {
  use stored <- result.try(setup.load() |> result.replace_error(NotNow))
  store(
    setup,
    stored.revision,
    list.map(langfuse_settings.names, fn(name) { #(name, "") }),
  )
}

fn store(
  setup: Setup,
  revision: Int,
  values: List(#(String, String)),
) -> Result(Int, Failure) {
  setup.store_checked(revision, [], values)
  |> result.map_error(fn(failure) {
    case failure {
      flow.StoreChanged -> SetupChanged
      flow.StoreFailed -> NotNow
    }
  })
}

fn settings(draft: Draft) -> List(#(String, String)) {
  [
    #(langfuse_settings.url_name, draft.url),
    #(langfuse_settings.public_key_name, draft.public_key),
    #(langfuse_settings.secret_key_name, draft.secret_key),
  ]
}

fn invalid(error: config.ConfigError) -> Failure {
  case error {
    config.TraceDestinationConflict -> DestinationConflict
    config.Missing(name)
    | config.Invalid(name)
    | config.Served(name)
    | config.TooLow(name, _)
    | config.NotRead(secret_store.NotRead(name:, ..)) -> Invalid(name)
  }
}
