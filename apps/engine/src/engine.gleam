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

const pause_ms = 1000

const model_pause_ms = 1000

pub fn main() -> Nil {
  case config.load() {
    // The one allowed panic: the process must stop with an error status.
    Error(error) ->
      panic as { "engine did not start: " <> config.describe(error) }
    Ok(config) -> serve(hub_client.http(config.hub_url), config, new_key())
  }
}

fn serve(send: Send, config: Config, key: String) -> Nil {
  case hub_client.claim(send, config.engine_token, key) {
    hub_client.Claimed(claimed) -> {
      let end = turn.run(send, claimed, model_pause_ms)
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
