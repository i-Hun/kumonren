//// Slice: read one version with its text, by its number or by a label.

import gleam/result
import registry/domain
import registry/ports

/// A number also reads drafts, so `scopes` have to fit the selector.
pub type Command {
  Command(
    scopes: List(String),
    scope: String,
    kind: domain.Kind,
    name: String,
    selector: domain.Selector,
  )
}

/// The version and its text.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(#(domain.Version, String), ports.StoreError) {
  let Command(scopes:, scope:, kind:, name:, selector:) = command
  use target <- result.try(
    {
      use target <- result.try(domain.target(scopes:, scope:, kind:, name:))
      domain.check_selector(selector) |> result.replace(target)
    }
    |> result.map_error(ports.Refused),
  )
  store.read_version(target, selector)
}
