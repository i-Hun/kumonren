//// A post of somebody whose browser is away starts only when the provider of the
//// company confirms them (ADR-0022, ADR-0055). Until then the post waits: it is
//// not stored as handled, and its channel stops there. The bot says why once.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import mattermost.{type Channel, type Post}
import people

/// The longest that a start waits for a provider that gives no answer.
const limit_seconds = 21_600

const closed = "Your access to Kumoren was closed by an administrator."

const sign_in_once =
  "Open Kumoren in your browser and sign in once, to confirm "
  <> "your access. Your message waits and starts then: you need not send it "
  <> "again. To cancel it, delete it here."

const no_answer =
  "Kumoren cannot confirm your access now: the sign-in service "
  <> "does not answer. Your message waits up to six hours and starts as soon as "
  <> "there is an answer."

const too_late =
  "This message was not started: the sign-in service gave no "
  <> "answer. Try later: send it again."

pub type Decision {
  Start
  /// The post is over; the person gets this text.
  TurnAway(reply: String)
}

/// An error leaves the post for a later pass.
pub fn decide(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  post: Post,
  person: String,
) -> Result(Decision, Nil) {
  case context.may_start(person) {
    Ok(True) -> Ok(Start)
    // An engine or another hub asks the provider at this moment. The next pass
    // knows the answer, so there is nothing to say and nothing to log.
    Ok(False) -> Error(Nil)
    Error(refusal) ->
      case refusal {
        people.PersonDisabled -> Ok(TurnAway(closed))
        people.NotSignedIn ->
          wait(bot, channel, mattermost.sign_in, sign_in_once)
        people.TryAgain(_) -> {
          let _ = log.failed(Error(refusal), "whether a person may start")
          use <- bool.guard(
            is_too_late(post.create_at, context.clock.now()),
            Ok(TurnAway(too_late)),
          )
          wait(bot, channel, mattermost.no_answer, no_answer)
        }
        people.AttemptRefused
        | people.ProviderRefused(_)
        | people.UnknownPerson
        | people.LocalUser
        | people.Failed(_) ->
          log.failed(Error(refusal), "whether a person may start")
      }
  }
}

/// Whether a post from this Unix time in milliseconds has waited long enough.
pub fn is_too_late(create_at_ms: Int, now_seconds: Int) -> Bool {
  now_seconds * 1000 - create_at_ms > limit_seconds * 1000
}

fn wait(
  bot: Mattermost,
  channel: Channel,
  reason: mattermost.Reason,
  text: String,
) -> Result(Decision, Nil) {
  use is_new <- result.try(
    mattermost.hold(
      bot.store,
      channel.id,
      reason,
      seen_ms: channel.last_post_at,
    )
    |> log.failed("a hold"),
  )
  use <- bool.guard(!is_new, Error(Nil))
  case bot.api.send(channel.id, text) |> log.failed("a reply") {
    Ok(Nil) -> Nil
    // The person knows nothing yet: the next pass says it again.
    Error(Nil) -> release(bot, channel.id)
  }
  Error(Nil)
}

pub fn read(
  bot: Mattermost,
  channel: String,
) -> Result(Option(mattermost.Hold), Nil) {
  mattermost.held(bot.store, channel) |> log.failed("a hold")
}

/// A hold that stays only keeps the bot from saying the same again.
pub fn release(bot: Mattermost, channel: String) -> Nil {
  let _ = mattermost.release(bot.store, channel) |> log.failed("a hold")
  Nil
}

/// A channel that waits for a sign-in can wait for days. Without a new post and
/// without the sign-in there is nothing to fetch from Mattermost.
pub fn is_quiet(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  account: String,
  held: Option(mattermost.Hold),
) -> Bool {
  case held {
    Some(hold) if hold.reason == mattermost.sign_in ->
      channel.last_post_at <= hold.seen_ms
      && case mattermost.person_of(bot.store, account) {
        Ok(Some(person)) ->
          context.may_start(person) == Error(people.NotSignedIn)
        Ok(None) | Error(_) -> False
      }
    Some(_) | None -> False
  }
}
