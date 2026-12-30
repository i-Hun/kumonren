import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog.{type Connection} as _
import sessions/refusal.{type Refusal}
import sessions/select_model/postgres

pub type SelectionError(error) {
  ModelNotSelected
  ModelUnavailable
  OtherModel
  BindFailed(Refusal)
  ReadFailed(error)
}

/// Only a newly accepted first message can choose. A replay is a read,
/// including when the original message predates model selection.
pub fn handle(
  transaction: Connection,
  session_id: String,
  first: Bool,
  requested: Option(String),
  read: fn() -> Result(Option(String), error),
  available: List(String),
) -> Result(Nil, SelectionError(error)) {
  use stored <- result.try(case first, requested {
    True, None -> Error(ModelNotSelected)
    True, Some(model) -> {
      use _ <- result.try(check(model, available))
      postgres.bind(transaction, session_id, model)
      |> result.map_error(BindFailed)
    }
    False, _ -> {
      use name <- result.try(read() |> result.map_error(ReadFailed))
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
