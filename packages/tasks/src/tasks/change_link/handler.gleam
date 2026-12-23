//// Slice: make a task wait for another one, or stop waiting.

import gleam/result
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  link: domain.Link,
  change: domain.LinkChange,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    domain.check_link(link) |> result.map_error(ports.Refused),
  )
  store.change_link(link, change)
}
