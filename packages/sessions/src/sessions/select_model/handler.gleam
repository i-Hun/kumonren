import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import sessions/refusal.{type Refusal}

pub type SelectionError {
  ModelNotSelected
  ModelUnavailable
  OtherModel
  BindingFailed(Refusal)
}

/// Only the first message can choose. Older sessions without a stored name
/// used the legacy model, even if the new request asks for another one.
pub fn handle(
  bind: fn(String) -> Result(String, Refusal),
  first: Bool,
  requested: Option(String),
  legacy: String,
  available: List(String),
) -> Result(Nil, SelectionError) {
  use candidate <- result.try(case first, requested {
    True, None -> Error(ModelNotSelected)
    True, Some(model) -> available_model(model, available)
    False, _ -> Ok(legacy)
  })
  use stored <- result.try(bind(candidate) |> result.map_error(BindingFailed))
  case requested {
    Some(name) if name != stored -> Error(OtherModel)
    Some(_) if first -> Ok(Nil)
    Some(_) | None -> available_model(stored, available) |> result.replace(Nil)
  }
}

fn available_model(
  model: String,
  available: List(String),
) -> Result(String, SelectionError) {
  case list.contains(available, model) {
    True -> Ok(model)
    False -> Error(ModelUnavailable)
  }
}
