import envoy
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import mattermost
import mattermost/database/sql
import pog
import storage

pub fn with_store(run: fn(mattermost.Store, pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 2)
  let assert Ok(started) = pog.start(config)
  run(mattermost.postgres(started.data), started.data)
  process.send_exit(started.pid)
}

pub fn fresh() -> String {
  crypto.strong_random_bytes(13) |> bit_array.base16_encode
}

pub fn forget_floor(db: pog.Connection) -> Nil {
  let assert Ok(_) = sql.forget_floor(db)
  Nil
}
