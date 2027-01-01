//// The tool `chat_message` of a turn: the agent of a person writes
//// first to the linked chat where the person wrote last. The text waits for a yes where the
//// person or the installation asks, and it goes once.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/answer
import hub/approval_target as target
import hub/context.{type Context, type Mattermost}
import hub/gateway
import hub/held_call.{type Allowed, type Call, Call}
import hub/mattermost/home
import hub/mattermost/log
import hub/mcp/free_call
import hub/outside
import hub/person_calls
import hub/reply
import hub/schedule_tool
import hub/send_reply
import hub/send_text
import hub/turn_access
import hub/unasked
import mattermost
import mattermost_notice
import mcp_calls
import person_autonomy.{Message}
import wisp.{type Response}

pub const tool = "chat_message"

/// Names the way of a message without a question. The channel is no part of it:
/// what was sent answers also after another link.
const place = "chat of the person"

const arguments_text =
  "not sent: the arguments must be an object with the string \"text\" alone"

/// Mattermost and Teams take a message in one post, so a longer one could be
/// allowed and never arrive. Bytes of the post as it goes, with its fence: they
/// bound both the characters that a service counts and its bytes.
const most_bytes = 16_000

const long_text =
  "not sent: the text is too long for one chat message. Make it shorter, or send a file in the conversation"

const unlinked_text = "not sent: your person has linked no chat account"

const gone_text =
  "not sent: the chat of this question is not linked any more; ask again"

const window_text =
  "not sent: the chat takes messages only after your person writes to the bot again"

const refused_text = "not sent: the chat refused the message or was not reached"

const hidden_text =
  "not sent: the text holds invisible or direction-changing characters, and nobody could see what goes out"

const sent_text = "sent to the chat of your person"

/// The tools of `schedule`, and with them `chat_message` for a person with a
/// linked chat.
pub fn with_schedule(
  context: Context,
  session_id: String,
  team: Option(String),
) -> Result(List(String), access.Obstacle) {
  use own <- result.try(schedule_tool.offered(context, session_id, team))
  case own, context.chats {
    [], _ | _, [] -> Ok(own)
    _, _ -> {
      use owner <- result.try(
        access.owner(context, session_id)
        |> result.replace_error(access.Unknown),
      )
      case home.of(context, owner) {
        Ok(Some(_)) -> Ok(list.append(own, [tool]))
        Ok(None) -> Ok(own)
        Error(_) -> Error(access.Unknown)
      }
    }
  }
}

type Destination {
  To(home: home.Home, bound: String)
  Unlinked
  /// The chat of the question is not linked any more.
  Gone
}

pub fn run(context: Context, call: Call) -> Response {
  use right <- turn_access.require_claim(context, call.grant)
  case answer.personal(call.arguments) {
    Error(_) -> send_reply.done(arguments_text)
    Ok(text) -> {
      // What was sent answers, whatever chat is linked now.
      use asked <- held_call.asked(context, call)
      use <- settled(context, call, asked)
      case destination(context, call, right.person, asked) {
        Error(_) -> reply.problem("try_again", 503)
        Ok(Unlinked) -> send_reply.done(unlinked_text)
        Ok(Gone) -> send_reply.done(gone_text)
        Ok(To(home.Home(bot:, channel:, ..), bound)) -> {
          let block = mattermost.code_block(bot.api.surface, text)
          use <- bool.lazy_guard(
            bit_array.byte_size(<<block:utf8>>) > most_bytes,
            fn() { send_reply.done(long_text) },
          )
          // The yes is for this chat: another link needs another call.
          let action = Call(..call, arguments: bound)
          use governed <- person_calls.governed(context, call.grant.session_id)
          let free = asked == None && person_calls.leaves(governed, Message)
          use <- bool.lazy_guard(free, fn() {
            freely(context, bot, channel, call, text, right.person, governed)
          })
          use allowed <- held_call.run(
            context,
            action,
            view: held_call.view(text),
          )
          once(context, bot, channel, action, text, allowed)
        }
      }
    }
  }
}

/// The chat to write to, and the arguments bound to it. A question that was
/// asked keeps its chat: the answer may come from another one, and the person
/// wrote there last then. A question of a version with one chat named the
/// channel alone; where two chats have such a channel, it is for neither.
/// `None` for `asked` takes the chat where the person wrote last.
fn destination(
  context: Context,
  call: Call,
  person: String,
  asked: Option(String),
) -> Result(Destination, mattermost.Failure) {
  use homes <- result.map(home.all(context, person))
  let bound = fn(one: home.Home, place: String) {
    #(one, target.bind(call.arguments, target.fingerprint(place)))
  }
  let now =
    list.map(homes, fn(one) {
      let place = mattermost.conversation(one.bot.api.surface)
      bound(one, place <> ":" <> one.channel)
    })
  case asked, now {
    _, [] -> Unlinked
    None, [first, ..] -> To(first.0, first.1)
    Some(asked), _ -> {
      let bears = fn(one: #(home.Home, String)) { one.1 == asked }
      let before = list.map(homes, fn(one) { bound(one, one.channel) })
      case list.filter(now, bears), list.filter(before, bears) {
        [one, ..], _ | [], [one] -> To(one.0, one.1)
        [], [] | [], [_, _, ..] -> Gone
      }
    }
  }
}

fn settled(
  context: Context,
  call: Call,
  asked: Option(String),
  otherwise: fn() -> Response,
) -> Response {
  case asked {
    Some(bound) ->
      held_call.recorded(context, Call(..call, arguments: bound), otherwise)
    None ->
      free_call.recorded(context, call, target.fingerprint(place), otherwise)
  }
}

/// Without a question. The record of the call, with its exact text, comes first.
fn freely(
  context: Context,
  bot: Mattermost,
  channel: String,
  call: Call,
  text: String,
  person: String,
  governed: person_calls.Governed,
) -> Response {
  use <- bool.lazy_guard(gateway.hides(text), fn() {
    send_reply.done(hidden_text)
  })
  case outside.reached(context, call.grant.session_id) {
    Error(unread) -> {
      wisp.log_warning("chat_message: " <> outside.detail(unread))
      reply.problem("try_again", 503)
    }
    Ok(outside) -> {
      let decided = fn(tx) {
        unasked.record_call(
          context,
          tx,
          governed,
          Message,
          call,
          person:,
          outside:,
        )
        |> result.replace_error(mcp_calls.TryAgain)
      }
      use <- send_text.unasked(
        context,
        call,
        place,
        gateway.timeout_ms,
        decided,
      )
      post(bot, channel, text)
    }
  }
}

/// The record comes first, so a repeated call sends nothing.
fn once(
  context: Context,
  bot: Mattermost,
  channel: String,
  call: Call,
  text: String,
  allowed: Allowed,
) -> Response {
  case held_call.begin(context, call, allowed) {
    Error(failure) -> held_call.not_begun(context, call, failure)
    Ok(Nil) ->
      held_call.finish(context, call, allowed, post(bot, channel, text))
  }
}

/// What the model reads, none when nobody knows what reached the chat. The text
/// goes as a block, so no link or image in it makes a client call an address.
fn post(bot: Mattermost, channel: String, text: String) -> Option(String) {
  let block = mattermost.code_block(bot.api.surface, text)
  let parts = mattermost.messages(bot.api.surface, block)
  let done =
    list.index_map(parts, fn(part, index) { #(index, part) })
    |> list.try_each(fn(next) {
      bot.api.send(channel, next.1, [])
      |> result.map_error(fn(failure) { #(next.0, failure) })
    })
  case done {
    Ok(Nil) -> Some(sent_text)
    Error(#(0, failure)) if failure == mattermost.outside_window ->
      Some(window_text)
    Error(#(index, failure)) -> {
      let _ =
        Error(mattermost.api_failure_to_string(failure))
        |> log.failed("a message of an agent")
      // After the first part the person has some of the text.
      case index == 0 && mattermost_notice.surely_not_sent(failure) {
        True -> Some(refused_text)
        False -> None
      }
    }
  }
}
