//// Reading, checking and saving the settings of a personal installation. A model
//// is stored only after it has answered.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/collector
import hub/config.{type Config}
import hub/langfuse_settings.{type Destination}
import hub/setup/draft
import hub/setup/environment
import hub/setup/media_settings
import model_probe

type Get =
  fn(String) -> Option(String)

/// The stored values with the number of the last save, and of the one in use.
/// `closed` names stored secrets that the vault does not open. They count as not
/// stored, and the next save puts them right.
pub type Stored {
  Stored(
    values: Dict(String, String),
    closed: List(String),
    revision: Int,
    applied: Int,
  )
}

pub type StoreDown {
  StoreDown
}

pub type CheckedStoreFailure {
  StoreChanged
  StoreFailed
}

/// What setup needs. After recording a save the API calls `restart`, which
/// returns at once and ends the hub a moment later so that the answer goes out.
pub type Setup {
  Setup(
    environment: Get,
    load: fn() -> Result(Stored, StoreDown),
    store: fn(List(#(String, String))) -> Result(Int, StoreDown),
    /// Saves only on this revision, and drops the stored values of the names.
    store_checked: fn(Int, List(String), List(#(String, String))) ->
      Result(Int, CheckedStoreFailure),
    probe: fn(Config) -> Result(Nil, model_probe.Failure),
    probe_langfuse: fn(Destination) -> Result(String, collector.SendFailure),
    restart: fn() -> Nil,
  )
}

pub type Failure {
  /// The store does not answer.
  NotNow
  Invalid(name: String)
  CheckFailed(model_probe.Failure)
  /// Another save won meanwhile. Nothing was saved.
  Changed
}

/// The stored values and what is in effect.
pub fn read(setup: Setup) -> Result(#(Stored, Get), Failure) {
  use stored <- result.map(setup.load() |> result.replace_error(NotNow))
  #(stored, environment.effective(stored.values, setup.environment))
}

/// Whether a person has chosen a model, here or in the environment, and the key
/// that they stored for it opens.
pub fn connected(stored: Stored, get: Get) -> Bool {
  use <- bool.guard(list.contains(stored.closed, "KUMONREN_MODEL_KEY"), False)
  dict.has_key(stored.values, "KUMONREN_MODEL")
  || case get("KUMONREN_MODEL") {
    Some("connect-a-model") | None -> False
    Some(_) -> True
  }
}

/// Stores nothing.
pub fn check(setup: Setup, wanted: draft.Model) -> Result(Nil, Failure) {
  use #(stored, get) <- result.try(read(setup))
  use found <- result.try(
    draft.model(get, setup.environment, stored.values, wanted) |> invalid,
  )
  setup.probe(found.config) |> result.map_error(CheckFailed)
}

pub fn save_model(setup: Setup, wanted: draft.Model) -> Result(Int, Failure) {
  use #(stored, get) <- result.try(read(setup))
  use found <- result.try(
    draft.model(get, setup.environment, stored.values, wanted) |> invalid,
  )
  use Nil <- result.try(
    setup.probe(found.config) |> result.map_error(CheckFailed),
  )
  save(setup, stored, found)
}

/// What is kept depends on what was read, so another save in between wins.
pub fn save_chat(setup: Setup, wanted: draft.Chat) -> Result(Int, Failure) {
  use #(stored, get) <- result.try(read(setup))
  use found <- result.try(
    draft.chat(get, setup.environment, stored.values, wanted) |> invalid,
  )
  save(setup, stored, found)
}

fn save(
  setup: Setup,
  stored: Stored,
  found: draft.Draft,
) -> Result(Int, Failure) {
  setup.store_checked(stored.revision, found.replaced, found.values)
  |> result.map_error(fn(failure) {
    case failure {
      StoreChanged -> Changed
      StoreFailed -> NotNow
    }
  })
}

pub fn save_media(
  setup: Setup,
  wanted: media_settings.Choice,
) -> Result(Int, Failure) {
  use #(_, get) <- result.try(read(setup))
  use found <- result.try(
    draft.media(setup.environment, get, wanted) |> invalid,
  )
  setup.store(found.values) |> result.replace_error(NotNow)
}

fn invalid(
  outcome: Result(draft.Draft, draft.Invalid),
) -> Result(draft.Draft, Failure) {
  result.map_error(outcome, fn(refused) { Invalid(refused.name) })
}
