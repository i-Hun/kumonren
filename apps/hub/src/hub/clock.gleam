//// The wall clock of the hub.

import gleam/time/timestamp

pub fn unix_seconds() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}
