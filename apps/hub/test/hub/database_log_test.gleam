//// A crash or a supervisor report prints the settings of a database pool into
//// the log, so the patched driver keeps no readable password in them.

import ffi_reports
import gleam/erlang/process
import gleam/string
import pog
import storage

pub fn a_report_of_a_pool_holds_no_password_test() -> Nil {
  let secret = "not-to-be-read-in-a-log"
  // Nothing listens there, so no connection is made.
  let url = "postgres://someone:" <> secret <> "@127.0.0.1:1/none"
  let assert Ok(settings) =
    storage.pool(process.new_name("reported_pool"), url, 1)
  let assert Ok(pool) = pog.start(settings)
  let reported = ffi_reports.pool_settings(pool.pid)
  assert string.contains(reported, "someone")
  assert !string.contains(reported, secret)
  process.unlink(pool.pid)
  process.kill(pool.pid)
}
