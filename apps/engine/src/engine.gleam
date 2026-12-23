//// Composition root of the engine: claims one turn at a time and runs it. It
//// keeps nothing: what matters is in the records of the hub.

import engine/config.{type Config}
import engine/hub_client.{type Send}
import engine/turn
import gleam/bit_array
import gleam/crypto
import gleam/erlang/process
import gleam/io
import gleam/string
import logging

const pause_ms = 1000

const model_pause_ms = 1000

pub fn main() -> Nil {
  // The Logger of Elixir comes with `ffi` and would print debug messages.
  logging.configure()
  let reason = case config.load() {
    Error(error) -> "engine did not start: " <> config.describe(error)
    Ok(config) ->
      "engine stopped: "
      <> exit_of(fn() {
        serve(hub_client.http(config.hub_url), config, new_key())
      })
  }
  // The one allowed panic: the process must stop with an error status.
  panic as reason
}

/// A turn runs in a process linked to its caller. A crash there would end the
/// main process by a signal, and Erlang then goes on without it, so nothing
/// would start the engine again. The main process therefore waits outside.
fn exit_of(run: fn() -> Nil) -> String {
  let monitor = process.spawn_unlinked(run) |> process.monitor
  process.new_selector()
  |> process.select_specific_monitor(monitor, fn(down) {
    string.inspect(down.reason)
  })
  |> process.selector_receive_forever
}

fn serve(send: Send, config: Config, key: String) -> Nil {
  case hub_client.claim(send, config.engine_token, key) {
    hub_client.Claimed(claimed) -> {
      let end =
        turn.run(
          send,
          claimed,
          model_pause_ms,
          finish_batches: config.finish_batches,
        )
      io.println("turn " <> claimed.id <> ": " <> string.inspect(end))
      serve(send, config, new_key())
    }
    hub_client.NothingToClaim -> {
      process.sleep(pause_ms)
      serve(send, config, new_key())
    }
    hub_client.Unknown -> {
      process.sleep(pause_ms)
      serve(send, config, key)
    }
    hub_client.ClaimRefused(code:) -> {
      io.println("claim refused: " <> code)
      process.sleep(pause_ms)
      serve(send, config, new_key())
    }
  }
}

fn new_key() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
