//// A post of somebody whose browser is away starts only when the provider of the
//// company confirms them. Until then the post waits: it is
//// not stored as handled, and its channel stops there. The bot says why once.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context, type Mattermost}
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import mattermost.{type Channel, type Post}
import mattermost_notice
import people

/// The longest that a start waits for a provider that gives no answer.
pub const limit_seconds = 21_600

const closed = "Your access to Kumonren was closed by an administrator."

const sign_in_once =
  "Open Kumonren in your browser and sign in once, to confirm "
  <> "your access. Your message waits and starts then: you need not send it "
  <> "again. To cancel it, delete it here."

const no_answer =
  "Kumonren cannot confirm your access now: the sign-in service "
  <> "does not answer. Your message waits up to six hours and starts as soon as "
  <> "there is an answer."

const too_late =
  "This message was not started: the sign-in service gave no "
  <> "answer. Try later: send it again."

/// What becomes of a post.
pub type Decision {
  Start
  /// The post is over; the person gets this text.
  TurnAway(reply: String)
}

/// An error leaves the post for a later pass. After `limit` seconds without an
/// answer of the provider the post is over.
pub fn decide(
  context: Context,
  bot: Mattermost,
  channel: Channel,
  post: Post,
  person: Recipient,
  limit limit: Int,
) -> Result(Decision, log.Postponed) {
  case context.may_start(person.id) {
    Ok(people.MayStart) -> {
      // The next silence begins its own time.
      release(bot, channel.id)
      Ok(Start)
    }
    // An engine or another hub asks the provider at this moment. The next pass
    // knows the answer, so there is nothing to say and nothing to log.
    Ok(people.AskAgain) -> Error(log.Waiting)
    Ok(people.NoAnswer(detail:)) -> {
      let _ = log.failed(Error(detail), "the word of the provider")
      use held <- result.try(wait(bot, channel, mattermost.no_answer))
      let waited =
        silence_seconds(held.seconds, post.create_at, context.clock.now())
      case waited > limit {
        True ->
          Ok(
            TurnAway(recipient.say(
              person.language,
              too_late,
              "Сообщение не обработано: служба входа не ответила. Отправьте его ещё раз позже.",
            )),
          )
        False ->
          say_once(
            bot,
            channel,
            held,
            recipient.say(
              person.language,
              no_answer,
              "Kumonren не может проверить ваш доступ: служба входа не отвечает. Мы подождём до шести часов и начнём обработку сообщения, как только получим ответ.",
            ),
          )
      }
    }
    Error(refusal) ->
      case refusal {
        people.PersonDisabled ->
          Ok(
            TurnAway(recipient.say(
              person.language,
              closed,
              "Администратор закрыл вам доступ к Kumonren.",
            )),
          )
        people.NotSignedIn -> {
          use held <- result.try(wait(bot, channel, mattermost.sign_in))
          say_once(
            bot,
            channel,
            held,
            recipient.say(
              person.language,
              sign_in_once,
              "Откройте Kumonren в браузере и войдите, чтобы подтвердить доступ. После входа начнётся обработка сообщения. Повторно отправлять его не нужно. Для отмены удалите его в этом чате.",
            ),
          )
        }
        // The database failed. That says nothing about the provider or the person.
        people.TryAgain(_)
        | people.AttemptRefused
        | people.ProviderRefused(_)
        | people.AwaitingApproval
        | people.UnknownPerson
        | people.LocalUser
        | people.Failed(_) ->
          log.failed(Error(refusal), "whether a person may start")
      }
  }
}

/// How long this post has waited for a silent provider: from the start of the
/// silence, or from the post when that is later. The database measured the first
/// time by its own clock.
pub fn silence_seconds(
  held_seconds: Int,
  create_at_ms: Int,
  now_seconds: Int,
) -> Int {
  int.min(held_seconds, now_seconds - create_at_ms / 1000)
}

fn wait(
  bot: Mattermost,
  channel: Channel,
  reason: mattermost.Reason,
) -> Result(mattermost.Held, log.Postponed) {
  mattermost.hold(bot.store, channel.id, reason, seen_ms: channel.last_post_at)
  |> log.failed("a hold")
}

/// The post waits.
fn say_once(
  bot: Mattermost,
  channel: Channel,
  held: mattermost.Held,
  text: String,
) -> Result(Decision, log.Postponed) {
  use <- bool.guard(held.wait != mattermost.begun, Error(log.Waiting))
  case bot.api.send(channel.id, text, []) {
    Ok(Nil) -> Nil
    Error(failure) -> {
      let _ =
        Error(mattermost.api_failure_to_string(failure))
        |> log.failed("a reply")
      case mattermost_notice.next(bot.api.surface, failure, once: False) {
        mattermost_notice.Never -> Nil
        // The person knows nothing yet: the next pass says it again.
        mattermost_notice.Later | mattermost_notice.CountsAsSent ->
          release(bot, channel.id)
      }
    }
  }
  Error(log.Waiting)
}

/// What the bot said in this channel about posts that wait.
pub fn read(
  bot: Mattermost,
  channel: String,
) -> Result(Option(mattermost.Hold), log.Postponed) {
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

/// Whose account is linked to a person who can never sign in must be able to
/// link it anew, so a link does not wait behind the posts that wait for that.
pub fn links_first(posts: List(Post)) -> List(Post) {
  let #(links, others) =
    list.partition(posts, fn(post) {
      case mattermost.command(post.message) {
        mattermost.Link(_) -> True
        mattermost.Approve(_)
        | mattermost.Deny(_)
        | mattermost.Stop
        | mattermost.Word(_)
        | mattermost.Start
        | mattermost.Message -> False
      }
    })
  list.append(links, others)
}
