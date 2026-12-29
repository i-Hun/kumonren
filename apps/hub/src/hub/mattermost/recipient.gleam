//// A language belongs to a person, never a chat, session or poller. Look it up
//// again when a delayed result is ready, not when the turn starts.

import gleam/option.{type Option, None, Some}
import gleam/string
import hub/mattermost/log
import mattermost
import people.{type Language, English, Russian}
import pog

pub type Recipient {
  Recipient(id: String, language: Language)
}

pub fn of(database: pog.Connection, person: String) -> Recipient {
  lookup(person, people.language(database, _))
}

/// A link may already have consumed its single-use code. Do not replay it
/// because a preference was unreadable; log the failure and reply in English.
pub fn lookup(
  person: String,
  preference: fn(String) -> Result(Option(String), people.Refusal),
) -> Recipient {
  let language = case
    preference(person) |> log.failed("the language of a person")
  {
    Ok(Some("ru")) -> Russian
    Ok(Some(_)) | Ok(None) | Error(_) -> English
  }
  Recipient(person, language)
}

pub fn say(language: Language, english: String, russian: String) -> String {
  case language {
    English -> english
    Russian -> russian
  }
}

/// Shared replies must not explain a person's refusal to the channel.
pub fn cannot_answer_here(language: Language) -> String {
  say(
    language,
    "I cannot answer you here. Open Kumonren in your browser to see why.",
    "Я не могу ответить вам здесь. Откройте Kumonren в браузере, чтобы узнать почему.",
  )
}

pub fn limit(language: Language, text: String) -> String {
  mattermost.limit(text, say(language, "truncated", "сокращено"))
}

/// Both sorts of card carry a UTC timestamp with microseconds from PostgreSQL.
/// The bot does not know which time zone a person's device uses.
pub fn deadline(language: Language, expires_at: String) -> String {
  case string.split_once(expires_at, "T") {
    Ok(#(date, time)) ->
      case string.split(date, "-"), string.split_once(time, ".") {
        [year, month, day], Ok(#(clock, _)) -> {
          let date = case language {
            English -> date
            Russian -> day <> "." <> month <> "." <> year <> ","
          }
          date <> " " <> clock <> " UTC"
        }
        _, _ -> expires_at
      }
    Error(Nil) -> expires_at
  }
}
