//// Reads the direct messages of the bot and brings results back to them. One
//// pass does both; nothing is kept between passes but what is in the store.

import gleam/erlang/process.{type Subject}
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import hub/context.{type Context}
import hub/guard
import hub/mattermost/delivery
import hub/mattermost/inbox

const every_ms = 2000

/// Two seconds pass between the end of a pass and the next one.
pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, period_ms: every_ms) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  context: Context,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    guard.run("mattermost pass failed", fn() { pass(context) })
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}

/// Reads first, so that an answer given in a post counts at once. Nothing
/// happens without a bot.
pub fn pass(context: Context) -> Nil {
  case context.mattermost {
    None -> Nil
    Some(mattermost) -> {
      inbox.read(context, mattermost)
      delivery.deliver(context, mattermost)
    }
  }
}
