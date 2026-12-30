import gleam/dict
import gleam/list
import gleam/option.{type Option}
import gleam/result
import pog
import rights/domain
import rights/ports.{type StoreError}
import rights/postgres as shared
import rights/team_profile/handler.{type Profile, Profile}
import rights/team_profile/sql
import storage

pub fn read(
  database: pog.Connection,
  person: String,
  wanted: Option(String),
) -> Result(List(Profile), StoreError) {
  use held <- result.try(shared.held(database, person))
  case handler.memberships(held, person, wanted) {
    [] -> Ok([])
    memberships -> {
      let scopes =
        list.map(memberships, fn(profile) { "team/" <> profile.slug })
      use stored <- result.map(
        shared.query(sql.read_profiles(database, scopes)),
      )
      let profiles =
        list.fold(stored.rows, dict.new(), fn(profiles, row) {
          dict.insert(profiles, row.scope, #(row.name, row.mark))
        })
      list.map(memberships, fn(profile) {
        case dict.get(profiles, "team/" <> profile.slug) {
          Ok(#(name, mark)) -> Profile(..profile, name:, mark:)
          Error(Nil) -> profile
        }
      })
    }
  }
}

pub fn save(
  database: pog.Connection,
  person: String,
  team: String,
  name: String,
  mark: String,
) -> Result(Profile, StoreError) {
  use scope <- result.try(
    domain.team(team) |> result.replace_error(ports.Refused(domain.NotFound)),
  )
  use tx <- storage.transaction(database, shared.store_error)
  // Role changes take the same lock. Read the lead's role after waiting.
  use _ <- result.try(shared.lock(tx, domain.Company))
  use held <- result.try(shared.held(tx, person))
  use Nil <- result.try(
    domain.allows(person, held, scope, domain.Publish)
    |> result.map_error(ports.Refused),
  )
  use profile <- result.try(
    handler.change(name, mark, team) |> result.map_error(ports.Refused),
  )
  sql.save_profile(tx, domain.scope_to_text(scope), profile.name, profile.mark)
  |> shared.query
  |> result.replace(profile)
}
