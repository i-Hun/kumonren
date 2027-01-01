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
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import hub/config
import hub/context.{type Context, type Mattermost}
import hub/mattermost/approver_notice
import hub/mattermost/calls/manager as calls
import hub/mattermost/card_notice
import hub/mattermost/delivery
import hub/mattermost/inbox
import hub/mattermost/log
import hub/mattermost/pushed_inbox
import hub/mattermost/settings.{type Settings}
import hub/mattermost/shared_inbox
import hub/web_providers
import mattermost
import mattermost_rooms as rooms

const every_ms = 2000

const membership_ms = 60_000

/// How long the other hubs wait for one that stopped in the middle of a pass.
/// The pass renews it before each message.
const lease_ms = 60_000

/// A poller for each bot; `chats` are their settings, in the same order.
pub fn add(
  tree: supervisor.Builder,
  context: Context,
  chats: List(Settings),
) -> supervisor.Builder {
  use tree, #(bot, chat) <- list.fold(list.zip(context.chats, chats), tree)
  supervisor.add(tree, supervised(context, bot, chat))
}

/// Two seconds pass between the end of a pass and the next one. `chat` is what
/// is set for this bot; a call of Mattermost needs it.
fn supervised(
  context: Context,
  bot: Mattermost,
  chat: Settings,
) -> supervision.ChildSpecification(Nil) {
  let settings = config.command_setting(calls.configured(_, Some(chat)))
  supervision.worker(fn() { start_with(context, bot, every_ms, settings) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  context: Context,
  bot: Mattermost,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  start_with(context, bot, period_ms, None)
}

fn start_with(
  context: Context,
  bot: Mattermost,
  period_ms: Int,
  settings: Option(calls.Config),
) -> actor.StartResult(Nil) {
  // Kept for the life of the poller: after a pass that crashed, the next one
  // goes on at once.
  let holder = new_holder()
  let refresh_every = membership_ms / int.max(period_ms, 1)
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    let manager = case settings {
      None -> Ok(None)
      Some(settings) ->
        case calls.start(context, settings) {
          Ok(started) -> Ok(Some(started.data))
          Error(_) -> Error("Mattermost Calls manager did not start")
        }
    }
    case manager {
      Ok(manager) -> {
        process.send_after(tick, period_ms, Nil)
        actor.initialised(#(tick, 0, manager)) |> Ok
      }
      Error(reason) -> Error(reason)
    }
  })
  |> actor.on_message(fn(state, _) {
    let #(tick, until_refresh, manager) = state
    let refresh = until_refresh <= 0
    web_providers.pass(context, "mattermost pass failed", fn(context) {
      read_and_deliver(context, bot, holder, lease_ms, refresh, manager)
    })
    process.send_after(tick, period_ms, Nil)
    let next = case refresh {
      True -> refresh_every
      False -> until_refresh
    }
    actor.continue(#(tick, next - 1, manager))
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
  read_and_deliver(context, bot, holder, lease_ms, False, None)
}

fn read_and_deliver(
  context: Context,
  bot: Mattermost,
  holder: String,
  lease_ms: Int,
  refresh: Bool,
  manager: Option(Subject(calls.Message)),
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
        None if refresh -> shared_inbox.refresh(context, bot)
        Some(rooms.Slack(..)) | Some(rooms.Telegram) | None -> Nil
      }
      inbox.read(context, bot, still_mine)
      shared_inbox.read_with(context, bot, still_mine, fn(mention, person) {
        calls.accept(manager, bot, mention, person)
      })
      pushed_inbox.read(context, bot, still_mine)
      delivery.deliver(context, bot, still_mine)
      approver_notice.tell(context, bot, still_mine)
      card_notice.tell(context, bot, still_mine)
    })
    |> log.failed("the lease of the chat")
  Nil
}

fn new_holder() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
