import envoy
import gleam/erlang/process
import pog
import storage

pub fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  with_pool(config, run)
}

pub fn without_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(config) =
    storage.fail_fast_pool(
      process.new_name("offline_pool"),
      "postgres://nobody@127.0.0.1:1/none",
      1,
    )
  with_pool(config, run)
}

fn with_pool(config: pog.Config, run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}
