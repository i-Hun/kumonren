//// Reads the direct messages of the bot and brings results back to them. One
//// pass does both; nothing is kept between passes but what is in the store.
//// With several hubs one of them runs a pass at a time, so each message is sent
//// by one of them.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import hub/context.{type Context}
import hub/guard
import hub/mattermost/delivery
import hub/mattermost/inbox
import hub/mattermost/log
import mattermost

const every_ms = 2000

/// How long the other hubs wait for one that stopped in the middle of a pass.
/// The pass renews it before each message.
const lease_ms = 60_000

/// Two seconds pass between the end of a pass and the next one.
pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, period_ms: every_ms) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  context: Context,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  // Kept for the life of the poller: after a pass that crashed, the next one
  // goes on at once.
  let holder = new_holder()
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    guard.run("mattermost pass failed", fn() {
      pass_as(context, holder, lease_ms:)
    })
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// One pass as a poller that has just started.
pub fn pass(context: Context) -> Nil {
  pass_as(context, new_holder(), lease_ms:)
}

/// Reads first, so that an answer given in a post counts at once. Nothing
/// happens without a bot, or while another hub runs a pass.
pub fn pass_as(
  context: Context,
  holder: String,
  lease_ms lease_ms: Int,
) -> Nil {
  case context.mattermost {
    None -> Nil
    Some(bot) -> {
      let _ =
        mattermost.alone(bot.store, holder, lease_ms, fn(still_mine) {
          inbox.read(context, bot, still_mine)
          delivery.deliver(context, bot, still_mine)
        })
        |> log.failed("the lease of the chat")
      Nil
    }
  }
}

fn new_holder() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
