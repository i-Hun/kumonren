//// Reads the direct messages of the bot, brings results back to them and tells
//// approvers of waiting calls. One pass does all; nothing is kept between passes
//// but what is in the store.
//// With several hubs one of them runs a pass at a time, so each message is sent
//// by one of them.

import gleam/bit_array
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import hub/config
import hub/context.{type Context}
import hub/guard
import hub/mattermost/approver_notice
import hub/mattermost/calls/manager as calls
import hub/mattermost/delivery
import hub/mattermost/inbox
import hub/mattermost/log
import hub/mattermost/pushed_inbox
import hub/mattermost/settings.{type Settings}
import hub/mattermost/shared_inbox
import mattermost
import mattermost_rooms as rooms

const every_ms = 2000

const membership_ms = 60_000

/// How long the other hubs wait for one that stopped in the middle of a pass.
/// The pass renews it before each message.
const lease_ms = 60_000

pub fn second_surface(
  context: Context,
  chat: Option(Settings),
) -> fn(supervisor.Builder) -> supervisor.Builder {
  fn(tree) {
    case context.mattermost, chat {
      Some(_), Some(chat) -> supervisor.add(tree, with_calls(context, chat))
      None, _ | _, None -> tree
    }
  }
}

/// Two seconds pass between the end of a pass and the next one.
fn with_calls(
  context: Context,
  chat: Settings,
) -> supervision.ChildSpecification(Nil) {
  let settings = config.command_setting(calls.configured(_, Some(chat)))
  supervision.worker(fn() { start_with(context, every_ms, settings) })
}

/// The first pass comes after `period_ms`. A crash costs one pass.
pub fn start(
  context: Context,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  start_with(context, period_ms, None)
}

fn start_with(
  context: Context,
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
    guard.run("mattermost pass failed", fn() {
      read_and_deliver(context, holder, lease_ms, refresh, manager)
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
  read_and_deliver(context, holder, lease_ms, False, None)
}

fn read_and_deliver(
  context: Context,
  holder: String,
  lease_ms: Int,
  refresh: Bool,
  manager: Option(Subject(calls.Message)),
) -> Nil {
  case context.mattermost {
    None -> Nil
    Some(bot) -> {
      let _ =
        mattermost.alone(bot.store, holder, lease_ms, fn(still_mine) {
          case context.pushed_rooms {
            Some(rooms.Slack(..) as slack) if refresh -> {
              let _ =
                rooms.refresh(context.database, slack)
                |> log.failed("the Slack bot's channels")
              Nil
            }
            None | Some(rooms.Telegram) | Some(rooms.Slack(..)) -> Nil
          }
          inbox.read(context, bot, still_mine)
          shared_inbox.read_with(context, bot, still_mine, fn(mention, person) {
            calls.accept(manager, bot, mention, person)
          })
          pushed_inbox.read(context, bot, still_mine)
          delivery.deliver(context, bot, still_mine)
          approver_notice.tell(context, bot, still_mine)
        })
        |> log.failed("the lease of the chat")
      Nil
    }
  }
}

fn new_holder() -> String {
  crypto.strong_random_bytes(16) |> bit_array.base16_encode
}
