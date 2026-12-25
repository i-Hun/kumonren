//// Whether the hub starts with this bucket.

import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process
import gleam/http/response
import gleam/int
import gleam/option
import gleam/string
import hub/objects_setting
import hub/support
import mist
import objects

/// A server that refuses every key.
fn refusing(run: fn(String) -> Nil) -> Nil {
  let opened = process.new_subject()
  let assert Ok(server) =
    fn(_) {
      response.new(403)
      |> response.set_body(
        mist.Bytes(bytes_tree.from_string("<Code>AccessDenied</Code>")),
      )
    }
    |> mist.new
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(opened, port) })
    |> mist.start
  let assert Ok(port) = process.receive(opened, 1000)
  run("http://127.0.0.1:" <> int.to_string(port))
  process.send_exit(server.pid)
}

fn bucket(name: String, url: String) -> objects.Bucket {
  let values = dict.from_list(support.settings()) |> dict.insert(name, url)
  let assert Ok(bucket) =
    objects_setting.read(fn(name) {
      dict.get(values, name) |> option.from_result
    })
  bucket
}

pub fn a_wrong_key_stops_the_hub_with_the_reason_test() -> Nil {
  use url <- refusing
  let assert Error(refusal) =
    objects_setting.check(bucket("KUMONREN_S3_URL", url))
  assert string.contains(
    objects_setting.refusal_to_string(refusal),
    "403 AccessDenied",
  )
}

/// Conversations work without files.
pub fn a_server_that_is_away_does_not_stop_the_hub_test() -> Nil {
  assert objects_setting.check(bucket("KUMONREN_S3_URL", "http://127.0.0.1:1"))
    == Ok(Nil)
}
