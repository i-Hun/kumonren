//// Slice: make a task wait for another one, or stop waiting.

import gleam/result
import tasks/checks
import tasks/domain
import tasks/ports

/// A link that is there already, or is absent already, is no error.
pub fn handle(
  store: ports.Store,
  link: domain.Link,
  change: domain.LinkChange,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    checks.check_link(link) |> result.map_error(ports.Refused),
  )
  store.change_link(link, change)
}
