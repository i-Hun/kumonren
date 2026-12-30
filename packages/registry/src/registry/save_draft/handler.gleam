//// Slice: start the next version of a record or change its draft.

import gleam/option.{type Option, None, Some}
import gleam/result
import registry/domain
import registry/save_draft/postgres
import registry/store.{type Store}
import registry/store_error

/// `seen` is `None` for a new version, else the digest of the draft that was
/// changed.
pub type Command {
  Command(
    scopes: List(String),
    scope: String,
    kind: domain.Kind,
    name: String,
    version: Int,
    body: String,
    seen: Option(String),
    person: String,
  )
}

/// The first version creates the record.
pub fn handle(
  store: Store,
  command: Command,
) -> Result(domain.Outcome, store_error.StoreError) {
  use #(target, draft) <- result.try(
    checked(command) |> result.map_error(store_error.Refused),
  )
  postgres.save(store, target, draft)
}

fn checked(
  command: Command,
) -> Result(#(domain.Target, domain.DraftWrite), domain.Refusal) {
  let Command(scopes:, scope:, kind:, name:, version:, body:, seen:, person:) =
    command
  use target <- result.try(domain.target(scopes:, scope:, kind:, name:))
  use _ <- result.try(domain.check_number(version, "version"))
  use text <- result.try(domain.text(body))
  use _ <- result.try(case seen {
    Some(sha256) -> domain.check_identifier(sha256, "seen")
    None -> Ok(Nil)
  })
  use _ <- result.map(domain.check_identifier(person, "person"))
  #(target, domain.DraftWrite(version:, text:, seen:, person:))
}
