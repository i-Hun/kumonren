//// Fixed claim loops, not supervised turns. Only the hub can reassign work.

import engine/config.{type Config}
import engine/hub_client.{type Send}
import engine/turn
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import gleam/string

const pause_ms = 1000

/// One worker for each turn that may run at once. The tree ends when all of
/// them have drained.
pub fn start(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
) -> actor.StartResult(supervisor.Supervisor) {
  // A crash restarts just this slot with no knowledge of its last claim.
  // A normal return means drained, so the last such return ends the tree.
  let child =
    supervision.worker(fn() {
      let pid = process.spawn(fn() { serve(config, send, draining, None) })
      Ok(actor.Started(pid:, data: Nil))
    })
    |> supervision.restart(supervision.Transient)
    |> supervision.significant(True)
  let tree =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.auto_shutdown(supervisor.AllSignificant)
  list.repeat(child, config.concurrency)
  |> list.fold(tree, supervisor.add)
  |> supervisor.start
}

fn serve(
  config: Config,
  send: Send,
  draining: fn() -> Bool,
  unresolved: Option(String),
) -> Nil {
  case draining() {
    True -> Nil
    False -> {
      let key = option.lazy_unwrap(unresolved, new_key)
      let next = case hub_client.claim(send, config.engine_token, key) {
        hub_client.Claimed(claimed) -> {
          let end =
            turn.run(
              send,
              claimed,
              pause_ms,
              finish_batches: config.finish_batches,
              draining:,
            )
          io.println("turn " <> claimed.id <> ": " <> string.inspect(end))
          None
        }
        hub_client.NothingToClaim -> {
          // An empty retry can overtake the original request at the hub.
          process.sleep(pause_ms)
          unresolved
        }
        hub_client.Unknown -> {
          process.sleep(pause_ms)
          Some(key)
        }
        hub_client.ClaimRefused(code:) -> {
          io.println("claim refused: " <> code)
          process.sleep(pause_ms)
          None
        }
      }
      serve(config, send, draining, next)
    }
  }
}

fn new_key() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
