//// The mode of a conversation that holds along the chain of cards that led to
//// it, and how a personal card shows it.

import api_keys
import autonomy_store
import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import hub/key_session
import person_autonomy.{
  type Conversation, type ConversationMode, AskAboutAll, Chosen, Full, Limited,
  Yolo,
}
import pog
import task_stuck
import task_threads

/// The settings could not be read now.
pub type Unread {
  Unread
}

/// The conversation, the one that made its card, and so on up to the one that a
/// person works in: a card may come from the run of another card.
pub fn chain(
  db: pog.Connection,
  board: String,
  session_id: String,
) -> Result(List(String), Unread) {
  origins(db, board, session_id, set.new())
}

fn origins(
  db: pog.Connection,
  board: String,
  session_id: String,
  seen: Set(String),
) -> Result(List(String), Unread) {
  use task <- result.try(
    task_threads.task_of(db, board, session_id) |> result.replace_error(Unread),
  )
  case task {
    None -> Ok([session_id])
    Some(task) -> {
      use origin <- result.try(
        task_stuck.origin_of(db, board, task) |> result.replace_error(Unread),
      )
      let seen = set.insert(seen, session_id)
      case origin {
        Some(origin) ->
          case set.contains(seen, origin) {
            True -> Ok([session_id])
            False ->
              origins(db, board, origin, seen)
              |> result.map(list.prepend(_, session_id))
          }
        None -> Ok([session_id])
      }
    }
  }
}

/// The mode of a conversation that holds for this chain, if any.
pub fn holding(
  db: pog.Connection,
  chain: List(String),
) -> Result(Option(Conversation), Unread) {
  use found <- result.map(
    list.try_map(chain, fn(session_id) {
      autonomy_store.conversation(db, session_id:)
      |> result.replace_error(Unread)
    }),
  )
  held_of(found)
}

/// The owner-scoped chains of any number of origins, in one query.
pub fn chains(
  db: pog.Connection,
  board: String,
  origins: List(String),
) -> Result(Dict(String, List(String)), Unread) {
  use links <- result.map(
    task_stuck.origin_links(db, board, origins) |> result.replace_error(Unread),
  )
  list.fold(origins, dict.new(), fn(chains, origin) {
    dict.insert(chains, origin, linked_chain(links, origin, set.new(), []))
  })
}

/// As `holding`, with one policy read for all the chains.
pub fn holding_of(
  db: pog.Connection,
  chains: Dict(String, List(String)),
) -> Result(Dict(String, Conversation), Unread) {
  let sessions = list.unique(list.flatten(dict.values(chains)))
  use modes <- result.map(
    autonomy_store.conversations(db, sessions) |> result.replace_error(Unread),
  )
  dict.fold(chains, dict.new(), fn(found, origin, chain) {
    let mode =
      list.map(chain, fn(session) {
        dict.get(modes, session) |> option.from_result
      })
    case held_of(mode) {
      Some(held) -> dict.insert(found, origin, held)
      None -> found
    }
  })
}

fn linked_chain(
  links: Dict(String, String),
  session: String,
  seen: Set(String),
  before: List(String),
) -> List(String) {
  let chain = [session, ..before]
  let seen = set.insert(seen, session)
  case dict.get(links, session) {
    Ok(origin) ->
      case set.contains(seen, origin) {
        True -> list.reverse(chain)
        False -> linked_chain(links, origin, seen, chain)
      }
    Error(Nil) -> list.reverse(chain)
  }
}

fn held_of(found: List(Option(Conversation))) -> Option(Conversation) {
  // "Ask about everything" holds wherever in the chain it was set: it only
  // adds. Else the conversation that the person works in decides.
  let asks_all =
    list.find_map(found, fn(one) {
      case one {
        Some(held) if held.mode == AskAboutAll -> Ok(held)
        Some(_) | None -> Error(Nil)
      }
    })
  case asks_all, list.last(found) {
    Ok(held), _ -> Some(held)
    Error(Nil), Ok(held) -> held
    Error(Nil), Error(Nil) -> None
  }
}

/// The modes that a person can set here with an effect. Where a key pays, the
/// settings of its person hold as they are. In the run of a card the
/// conversation that made it decides, and only asking about everything adds to
/// it.
pub fn choices(
  db: pog.Connection,
  board: String,
  session_id: String,
) -> Result(List(ConversationMode), Unread) {
  case api_keys.payer(db, session_id:) {
    Error(trouble) -> {
      key_session.log(trouble)
      Error(Unread)
    }
    Ok(Some(_)) -> Ok([])
    Ok(None) -> {
      use found <- result.map(chain(db, board, session_id))
      case found {
        [_] -> [Chosen(Limited), Chosen(Full), Chosen(Yolo), AskAboutAll]
        _ -> [AskAboutAll]
      }
    }
  }
}

/// What holds for a card of this board, with the words that asked for it.
pub fn of_card(
  db: pog.Connection,
  board: String,
  task_id: String,
) -> Result(Option(Conversation), Unread) {
  use origin <- result.try(
    task_stuck.origin_of(db, board, task_id) |> result.replace_error(Unread),
  )
  case origin {
    None -> Ok(None)
    Some(origin) -> {
      use found <- result.try(chain(db, board, origin))
      holding(db, found)
    }
  }
}

pub fn to_json(held: Conversation) -> Json {
  json.object([
    #("mode", json.string(mode_word(held.mode))),
    #("quote", json.nullable(held.quote, json.string)),
  ])
}

/// What the person reads about one conversation: its own mode and what can be
/// set there.
pub fn state_fields(
  held: Option(Conversation),
  choices: List(ConversationMode),
) -> List(#(String, Json)) {
  let word = fn(mode) { json.string(mode_word(mode)) }
  [
    #("mode", json.nullable(option.map(held, fn(one) { one.mode }), word)),
    #("choices", json.array(choices, word)),
  ]
}

fn mode_word(mode: ConversationMode) -> String {
  case mode {
    Chosen(mode) -> person_autonomy.mode_word(mode)
    AskAboutAll -> "ask"
  }
}

/// The mode that a word of the API names.
pub fn mode(word: String) -> Result(ConversationMode, Unread) {
  case word {
    "ask" -> Ok(AskAboutAll)
    _ ->
      person_autonomy.mode(word)
      |> result.map(Chosen)
      |> result.replace_error(Unread)
  }
}
