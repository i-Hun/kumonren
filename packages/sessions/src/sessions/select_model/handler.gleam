import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result

pub type SelectionError(error) {
  ModelNotSelected
  ModelUnavailable
  OtherModel
  StoreFailed(error)
}

/// Only a newly accepted first message can choose. A replay is a read,
/// including when the original message predates model selection.
pub fn handle(
  bind: fn(String) -> Result(String, error),
  first: Bool,
  requested: Option(String),
  read: fn() -> Result(Option(String), error),
  available: List(String),
) -> Result(Nil, SelectionError(error)) {
  use stored <- result.try(case first, requested {
    True, None -> Error(ModelNotSelected)
    True, Some(model) -> {
      use _ <- result.try(check(model, available))
      bind(model) |> result.map_error(StoreFailed)
    }
    False, _ -> {
      use name <- result.try(read() |> result.map_error(StoreFailed))
      option.to_result(name, ModelUnavailable)
    }
  })
  case requested {
    Some(name) if name != stored -> Error(OtherModel)
    Some(_) if first -> Ok(Nil)
    Some(_) | None -> check(stored, available)
  }
}

fn check(
  model: String,
  available: List(String),
) -> Result(Nil, SelectionError(error)) {
  case list.contains(available, model) {
    True -> Ok(Nil)
    False -> Error(ModelUnavailable)
  }
}
