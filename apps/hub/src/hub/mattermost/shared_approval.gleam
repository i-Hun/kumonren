//// `yes` or `no` of a sender to the card that waits in their thread.

import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/shared_card
import hub/shared_thread
import mattermost
import mattermost_cards as cards
import mattermost_rooms as rooms

/// The reply to an answer. `forget` names a conversation whose card is dropped
/// only after the mention is marked, so that a repeat before that answers the
/// same card.
pub type Answered {
  Answered(reply: String, forget: Option(String))
}

type Word {
  Yes
  No
}

/// `None` for every other mention: it drops the card that waited and goes on as
/// it would without one.
pub fn answer(
  context: Context,
  bot: mattermost.Surface,
  room: String,
  root: String,
  request: String,
  person: Recipient,
  asks: Bool,
) -> Result(Option(Answered), log.Postponed) {
  use found <- result.try(
    rooms.find_thread(context.database, room, root, person.id)
    |> log.failed("a thread"),
  )
  case found {
    None -> Ok(None)
    Some(session_id) -> {
      use card <- result.try(
        cards.find(context.database, session_id) |> log.failed("a card"),
      )
      case card, word(request) {
        None, Some(Yes) | None, Some(No) | None, None -> Ok(None)
        Some(card), Some(Yes) if asks && card.shown ->
          agreed(context, bot, room, root, person, session_id, card)
          |> result.map(Some)
        Some(card), Some(No) if asks && card.shown -> {
          use Nil <- result.map(drop(context, session_id))
          Some(Answered(
            recipient.say(
              person.language,
              "Dropped: no card was created.",
              "Отменено: карточка не создана.",
            ),
            None,
          ))
        }
        Some(_), Some(Yes) | Some(_), Some(No) | Some(_), None ->
          drop(context, session_id) |> result.replace(None)
      }
    }
  }
}

fn word(request: String) -> Option(Word) {
  case string.lowercase(string.trim(request)) {
    "yes" | "да" -> Some(Yes)
    "no" | "нет" -> Some(No)
    _ -> None
  }
}

fn drop(context: Context, session_id: String) -> Result(Nil, log.Postponed) {
  cards.drop(context.database, session_id) |> log.failed("a card")
}

/// Everything is asked anew: the person may no longer do what was proposed.
fn agreed(
  context: Context,
  surface: mattermost.Surface,
  room: String,
  root: String,
  person: Recipient,
  session_id: String,
  card: cards.Card,
) -> Result(Answered, log.Postponed) {
  let say = fn(english, russian) {
    Ok(Answered(
      recipient.say(person.language, english, russian),
      Some(session_id),
    ))
  }
  let none = fn() {
    say(
      "No card: you may not create it here now.",
      "Карточка не создана: сейчас вам нельзя создать её здесь.",
    )
  }
  case card.expired {
    True ->
      say(
        "The card expired after one hour and was not created. Ask again.",
        "Прошёл час: предложение устарело, карточка не создана. Попросите снова.",
      )
    False -> {
      let mark = rooms.Mark(room:, root:, person: person.id, linked: True)
      case shared_thread.standing(context, mark) {
        shared_thread.Unknown ->
          log.failed(Error(shared_thread.Unread), "a shared channel")
        shared_thread.Open(team: Some(team), ..) if team == card.team ->
          case
            shared_card.create(
              context,
              person.id,
              team,
              card.turn_id,
              card.title,
              card.description,
            )
          {
            shared_card.Made -> {
              let block = mattermost.code_block(surface, card.title)
              say("Card created:\n" <> block, "Карточка создана:\n" <> block)
            }
            shared_card.Busy -> log.missing("a card")
            shared_card.Refused(_) -> none()
          }
        shared_thread.Open(..) | shared_thread.Closed -> none()
      }
    }
  }
}
