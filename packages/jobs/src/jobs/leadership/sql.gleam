//// This module contains the code to run the sql queries defined in
//// `./src/jobs/leadership/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `campaign` query
/// defined in `./src/jobs/leadership/sql/campaign.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CampaignRow {
  CampaignRow(epoch: Int)
}

/// Zero means that another direct session owns the lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn campaign(
  db: pog.Connection,
) -> Result(pog.Returned(CampaignRow), pog.QueryError) {
  let decoder = {
    use epoch <- decode.field(0, decode.int)
    decode.success(CampaignRow(epoch:))
  }

  "-- Zero means that another direct session owns the lock.
select jobs.campaign() as epoch;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `fence` query
/// defined in `./src/jobs/leadership/sql/fence.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FenceRow {
  FenceRow(holder: Bool)
}

/// A transaction-local label also covers jobs inserted on this connection.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn fence(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(FenceRow), pog.QueryError) {
  let decoder = {
    use holder <- decode.field(0, decode.bool)
    decode.success(FenceRow(holder:))
  }

  "-- A transaction-local label also covers jobs inserted on this connection.
select jobs.fence(set_config('application_name', 'kumonren:' || $1::bigint, true))
       = pg_backend_pid() as holder;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `fence_stream` query
/// defined in `./src/jobs/leadership/sql/fence_stream.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FenceStreamRow {
  FenceStreamRow(backend: Int)
}

/// The stream has no tenure. Fence its transaction against the current one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn fence_stream(
  db: pog.Connection,
) -> Result(pog.Returned(FenceStreamRow), pog.QueryError) {
  let decoder = {
    use backend <- decode.field(0, decode.int)
    decode.success(FenceStreamRow(backend:))
  }

  "-- The stream has no tenure. Fence its transaction against the current one.
select jobs.fence(set_config('application_name', 'kumonren:' || epoch, true)) as backend
from jobs.leadership;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `keep_alive` query
/// defined in `./src/jobs/leadership/sql/keep_alive.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeepAliveRow {
  KeepAliveRow(
    idle: String,
    probe_interval: String,
    probes: String,
    unacknowledged: String,
  )
}

/// The server drops a silent peer after about 25 seconds, also while an answer
/// to it waits to be acknowledged. A Unix socket ignores these.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_alive(
  db: pog.Connection,
) -> Result(pog.Returned(KeepAliveRow), pog.QueryError) {
  let decoder = {
    use idle <- decode.field(0, decode.string)
    use probe_interval <- decode.field(1, decode.string)
    use probes <- decode.field(2, decode.string)
    use unacknowledged <- decode.field(3, decode.string)
    decode.success(KeepAliveRow(
      idle:,
      probe_interval:,
      probes:,
      unacknowledged:,
    ))
  }

  "-- The server drops a silent peer after about 25 seconds, also while an answer
-- to it waits to be acknowledged. A Unix socket ignores these.
select set_config('tcp_keepalives_idle', '10', false) as idle,
       set_config('tcp_keepalives_interval', '5', false) as probe_interval,
       set_config('tcp_keepalives_count', '3', false) as probes,
       set_config('tcp_user_timeout', '25000', false) as unacknowledged;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
