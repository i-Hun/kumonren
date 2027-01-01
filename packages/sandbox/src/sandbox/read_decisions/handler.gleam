//// Slice: tell what was decided about the connections of the sandboxes since the
//// last look.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import sandbox/domain.{type Decision}
import sandbox/ports.{type Driver, type DriverError}

/// The time of the last decision that was told, for every sandbox.
pub type Seen =
  Dict(String, Int)

/// After an error nothing was told, so the caller repeats with the same `seen`.
pub fn handle(
  driver: Driver,
  seen: Seen,
) -> Result(#(List(#(String, Decision)), Seen), DriverError) {
  use names <- result.try(driver.recorded())
  use #(told, next), name <- list.try_fold(names, #([], dict.new()))
  let key = domain.value(name)
  let last = dict.get(seen, key) |> result.unwrap(0)
  let answer = driver.decisions(name, last)
  use decisions <- result.map(case answer {
    // It was removed after the list was made.
    Error(ports.NotRunning) -> Ok([])
    Ok(_) | Error(ports.Unavailable(_)) | Error(ports.Refused(_)) -> answer
  })
  let new = list.filter(decisions, fn(decision) { decision.at > last })
  let last = list.fold(new, last, fn(_, decision) { decision.at })
  let new = list.map(new, fn(decision) { #(key, decision) })
  #(list.append(told, new), dict.insert(next, key, last))
}
