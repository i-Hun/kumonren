//// Keeps the providers of an administrator in PostgreSQL.

import gleam/dict
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import models/providers/domain.{type Model, type Settings, Model, Settings}
import models/providers/sql
import pog
import storage

/// A provider with its key as the vault of the caller sealed it.
pub type Stored {
  Stored(
    name: String,
    settings: Settings,
    /// Empty when a cloud role signs in.
    sealed_key: BitArray,
    models: List(Model),
    revision: Int,
  )
}

pub fn all(database: pog.Connection) -> Result(List(Stored), storage.Failure) {
  use found <- result.try(
    sql.list(database) |> result.map_error(storage.failure),
  )
  list.try_map(found.rows, fn(row) {
    use kind <- result.try(
      list.key_find(domain.kinds, row.kind)
      |> result.replace_error(storage.Defect("kind of a model provider")),
    )
    use models <- result.map(
      json.parse(row.models, decode.list(model_decoder()))
      |> result.replace_error(storage.Defect("models of a model provider")),
    )
    Stored(
      name: row.name,
      settings: Settings(
        kind:,
        address: row.address,
        region: row.region,
        project: row.project,
        sign_in: case row.sign_in {
          "key" -> domain.Key
          _ -> domain.CloudRole(row.role)
        },
      ),
      sealed_key: row.sealed_key,
      models:,
      revision: row.revision,
    )
  })
}

/// Adds a provider without a revision and changes that revision of one. Gives
/// the new revision, or `None` when somebody else was first.
pub fn save(
  database: pog.Connection,
  stored: Stored,
  revision revision: Option(Int),
) -> Result(Option(Int), storage.Failure) {
  let Stored(name:, settings:, sealed_key:, models:, ..) = stored
  let Settings(kind:, address:, region:, project:, sign_in:) = settings
  let kind = domain.kind_name(kind)
  let #(sign_in, role) = case sign_in {
    domain.Key -> #("key", "")
    domain.CloudRole(role:) -> #("role", role)
  }
  let models = json.array(models, model_json)
  case revision {
    None ->
      sql.add(
        database,
        name,
        kind,
        address,
        region,
        project,
        sign_in,
        role,
        sealed_key,
        models,
      )
      |> result.map(fn(saved) { first(saved.rows, fn(row) { row.revision }) })
    Some(revision) ->
      sql.change(
        database,
        name,
        revision,
        kind,
        address,
        region,
        project,
        sign_in,
        role,
        sealed_key,
        models,
      )
      |> result.map(fn(saved) { first(saved.rows, fn(row) { row.revision }) })
  }
  |> result.map_error(storage.failure)
}

/// Whether there was such a provider.
pub fn remove(
  database: pog.Connection,
  name: String,
) -> Result(Bool, storage.Failure) {
  sql.remove(database, name)
  |> result.map(fn(removed) { removed.rows != [] })
  |> result.map_error(storage.failure)
}

/// Whether the key was still the one of `before`.
pub fn replace_key(
  database: pog.Connection,
  before before: Stored,
  sealed_key sealed_key: BitArray,
) -> Result(Bool, storage.Failure) {
  sql.replace_key(database, before.name, before.sealed_key, sealed_key)
  |> result.map(fn(replaced) { replaced.rows != [] })
  |> result.map_error(storage.failure)
}

fn first(rows: List(row), read: fn(row) -> Int) -> Option(Int) {
  list.first(rows) |> result.map(read) |> option.from_result
}

fn model_json(model: Model) -> Json {
  json.object([
    #("name", json.string(model.name)),
    #(
      "settings",
      json.object(
        list.map(model.settings, fn(setting) {
          #(setting.0, json.string(setting.1))
        }),
      ),
    ),
  ])
}

fn model_decoder() -> decode.Decoder(Model) {
  use name <- decode.field("name", decode.string)
  use settings <- decode.field(
    "settings",
    decode.dict(decode.string, decode.string),
  )
  decode.success(Model(name:, settings: dict.to_list(settings)))
}
