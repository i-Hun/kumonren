//// Fetches an image that is not on this computer. That may take longer than a
//// start waits, so a process of its own does it, and the next starts look at
//// how far it is.

import ffi
import gleam/erlang/process
import gleam/list
import gleam/result
import gleam/string
import gleam/uri
import sandbox/docker/api.{type Engine}
import sandbox/ports.{type DriverError}

const limit_ms = 1_800_000

/// So long a failure is told to those who ask, before the next attempt.
const failure_ms = 15_000

const underway = ""

/// Ok while it is on its way: the caller looks again. Docker asks the registry
/// without a sign-in, so an image that needs one is pulled by hand.
pub fn fetch(engine: Engine, image: String) -> Result(Nil, DriverError) {
  let key = "docker image " <> engine.name <> " " <> image
  case ffi.kept(key, ffi.wall_ms()) {
    Ok(#(said, _)) if said == underway -> Ok(Nil)
    Ok(#(failure, _)) -> Error(ports.Refused(failure))
    Error(_) -> {
      ffi.keep(key, underway, ffi.wall_ms() + limit_ms)
      process.spawn_unlinked(fn() {
        let #(said, until) = case pull(engine, image) {
          Ok(Nil) -> #(underway, 0)
          Error(NotPulled(why)) -> #(why, ffi.wall_ms() + failure_ms)
        }
        ffi.keep(key, said, until)
      })
      Ok(Nil)
    }
  }
}

type NotPulled {
  NotPulled(why: String)
}

fn pull(engine: Engine, image: String) -> Result(Nil, NotPulled) {
  let failed = fn(why) {
    NotPulled("the image " <> image <> " cannot be pulled: " <> why)
  }
  let path = "/images/create?fromImage=" <> uri.percent_encode(tagged(image))
  use pulled <- result.try(
    api.download(engine, path, timeout_ms: limit_ms)
    |> result.map_error(fn(failure) { failed(api.failure_to_string(failure)) }),
  )
  // Docker writes its progress, and with the same status that it gave up.
  case pulled.status, string.contains(pulled.body, "\"errorDetail\"") {
    200, False -> Ok(Nil)
    200, True -> Error(failed("the download was broken off"))
    _, _ -> Error(failed(api.message(pulled)))
  }
}

/// Docker would pull every tag of a name that has none.
fn tagged(image: String) -> String {
  let last = string.split(image, "/") |> list.last |> result.unwrap(image)
  case string.contains(last, ":") {
    True -> image
    False -> image <> ":latest"
  }
}
