import gleam/option.{type Option, None}
import gleam/result
import pog
import sessions/refusal.{type Refusal}
import sessions/select_model/sql
import storage

pub fn read(
  database: pog.Connection,
  session_id: String,
) -> Result(Option(String), Refusal) {
  use rows <- result.map(
    sql.session_model(database, session_id) |> result.map_error(failed),
  )
  case rows.rows {
    [] -> None
    [row, ..] -> row.model_name
  }
}

pub fn bind(
  transaction: pog.Connection,
  session_id: String,
  model: String,
) -> Result(String, Refusal) {
  use rows <- result.try(
    storage.write(transaction, sql.bind_model(_, session_id, model))
    |> result.map_error(failed),
  )
  case rows.rows {
    [] -> Error(refusal.UnknownSession)
    [row] -> Ok(row.model_name)
    _ -> Error(refusal.StoreDefect("multiple models for one session"))
  }
}

fn failed(error: pog.QueryError) -> Refusal {
  case storage.failure(error) {
    storage.Unavailable -> refusal.TryAgain
    storage.Constraint(name) -> refusal.StoreDefect(name)
    storage.Defect(detail) -> refusal.StoreDefect(detail)
  }
}
