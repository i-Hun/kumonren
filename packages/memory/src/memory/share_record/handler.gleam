//// Slice: copy an own record into a team. Nothing else makes a team record.

import gleam/result
import memory/domain
import memory/ports
import memory/share_record/postgres
import pog.{type Connection} as _

/// The original stays with the person. A repeat gives the copy that is there.
pub fn handle(
  database: Connection,
  share: ports.NewShare,
) -> Result(ports.Copy, ports.StoreError) {
  use _ <- result.try(
    domain.check_id(share.copy_id, "copy_id") |> result.map_error(ports.Refused),
  )
  postgres.share(database, share)
}
