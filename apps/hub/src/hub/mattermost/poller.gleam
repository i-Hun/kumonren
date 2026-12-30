//// Reads the direct messages of the bot, brings results back to them and tells
//// approvers of waiting calls. One pass does all; nothing is kept between passes
//// but what is in the store.
//// Each chat has a poller, so a slow one holds up no other. With several hubs one
//// of them runs a pass over a chat at a time, so each message is sent by one.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import hub/context.{type Context, type Mattermost}
import hub/mattermost/approver_notice
import hub/mattermost/delivery
import hub/mattermost/inbox
import hub/mattermost/log
import hub/mattermost/pushed_inbox
import hub/mattermost/shared_inbox
import hub/web_providers
import mattermost
import mattermost_rooms as rooms

const every_ms = 2000

const membership_ms = 60_000

/// How long the other hubs wait for one that stopped in the middle of a pass.
/// The pass renews it before each message.
const lease_ms = 60_000

/// Two seconds pass between the end of a pass and the next one.
pub fn supervised(
  context: Context,
  bot: Mattermost,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, bot, period_ms: every_ms) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  context: Context,
  bot: Mattermost,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  // Kept for the life of the poller: after a pass that crashed, the next one
  // goes on at once.
  let holder = new_holder()
  let refresh_every = membership_ms / int.max(period_ms, 1)
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(#(tick, 0)) |> Ok
  })
  |> actor.on_message(fn(state, _) {
    let #(tick, until_refresh) = state
    let refresh = until_refresh <= 0
    web_providers.pass(context, "mattermost pass failed", fn(context) {
      read_and_deliver(context, bot, holder, lease_ms, refresh)
    })
    process.send_after(tick, period_ms, Nil)
    let next = case refresh {
      True -> refresh_every
      False -> until_refresh
    }
    actor.continue(#(tick, next - 1))
  })
  |> actor.start
}

/// One pass over each chat as pollers that have just started.
pub fn pass(context: Context) -> Nil {
  use bot <- list.each(context.chats)
  pass_as(context, bot, new_holder(), lease_ms:)
}

/// Reads first, so that an answer given in a post counts at once. Nothing
/// happens while another hub runs a pass.
pub fn pass_as(
  context: Context,
  bot: Mattermost,
  holder: String,
  lease_ms lease_ms: Int,
) -> Nil {
  read_and_deliver(context, bot, holder, lease_ms, False)
}

fn read_and_deliver(
  context: Context,
  bot: Mattermost,
  holder: String,
  lease_ms: Int,
  refresh: Bool,
) -> Nil {
  let _ =
    mattermost.alone(bot.store, holder, lease_ms, fn(still_mine) {
      case pushed_inbox.source(context, bot) {
        Some(rooms.Slack(..) as slack) if refresh -> {
          let _ =
            rooms.refresh(context.database, slack)
            |> log.failed("the Slack bot's channels")
          Nil
        }
        Some(rooms.Slack(..)) | Some(rooms.Telegram) | None -> Nil
      }
      inbox.read(context, bot, still_mine)
      shared_inbox.read(context, bot, still_mine)
      pushed_inbox.read(context, bot, still_mine)
      delivery.deliver(context, bot, still_mine)
      approver_notice.tell(context, bot, still_mine)
    })
    |> log.failed("the lease of the chat")
  Nil
}

fn new_holder() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
