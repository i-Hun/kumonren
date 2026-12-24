//// Slice: start the next version of a record or change its draft.

import gleam/option.{type Option, None, Some}
import gleam/result
import registry/domain
import registry/ports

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
  store: ports.Store,
  command: Command,
) -> Result(domain.Outcome, ports.StoreError) {
  use #(target, draft) <- result.try(
    checked(command) |> result.map_error(ports.Refused),
  )
  store.save_draft(target, draft)
}

fn checked(
  command: Command,
) -> Result(#(domain.Target, ports.Draft), domain.Refusal) {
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
  #(target, ports.Draft(version:, text:, seen:, person:))
}
