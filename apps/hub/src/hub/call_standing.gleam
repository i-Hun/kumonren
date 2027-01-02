//// Whose settings and which limits hold for many calls, for the preview of the
//// permission rules. It is what `ceiling` and `person_calls` say about one
//// conversation, in a number of queries that follows the people and not the
//// calls. Only a part of an open split and a conversation on a board that limits
//// single cards are asked about one by one.

import api_keys
import autonomy_ceiling.{type Limits, Limits}
import autonomy_store
import delegation
import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import hub/autonomy
import hub/ceiling
import hub/context.{type Context, Context}
import hub/conversation_rule
import hub/paying_session
import people
import person_autonomy.{
  type ConversationMode, type Level, type Settings, Unlimited,
}
import rights_of_many

/// Something could not be read now.
pub type Unread {
  Unread
}

/// `limit` is the one of the board and its cards, apart from the level of the
/// installation. Without `own` no settings of a person count, and
/// `asks_critical` says whether a team asks before a critical action.
pub type Standing {
  Standing(limit: Level, own: Option(Own), asks_critical: Bool)
}

pub type Own {
  /// `program`: a key of the person pays for it.
  Own(
    limit: Level,
    settings: Settings,
    mode: Option(ConversationMode),
    program: Bool,
  )
}

pub type Standings {
  Standings(
    /// What each person may use now.
    scopes: Dict(String, List(String)),
    settings: Dict(String, Settings),
    limits: Dict(String, Limits),
    /// The teams whose agent does not ask before a critical action.
    unasked: Set(String),
    conversations: Dict(String, Standing),
  )
}

/// Of these people and these conversations.
pub fn read(
  context: Context,
  people people: List(String),
  conversations conversations: List(String),
) -> Result(Standings, Unread) {
  let database = context.database
  use scopes <- read_from(rights_of_many.scopes(database, people:))
  use all <- read_from(autonomy_ceiling.all(database))
  let limits = list.fold(all, dict.new(), limited)
  use payers <- result.try(payers(context, conversations))
  let roots = dict.values(payers) |> list.unique
  use owners <- read_from(rights_of_many.owners(
    database,
    sessions: roots,
    otherwise: people.local_user.id,
  ))
  use paid <- read_from(api_keys.paid_sessions(database, roots))
  let personal = dict.filter(owners, fn(_, owner) { owner.1 == None })
  use settings <- read_from(autonomy_store.settings_for_people(
    database,
    list.append(people, list.map(dict.values(personal), fn(one) { one.0 }))
      |> list.unique,
  ))
  use chains <- result.try(chains(context, personal))
  use modes <- read_from(conversation_rule.holding_of(database, chains))
  use unasked <- read_from(autonomy_ceiling.unasked_teams(database))
  let unasked = set.from_list(unasked)
  let found =
    Standings(scopes:, settings:, limits:, unasked:, conversations: dict.new())
  // The limit alone, without the level of the installation.
  let free = Context(..context, autonomy: autonomy.Full)
  let limit = fn(board, asked) {
    let Limits(board: level, tasks:) = limits_of(found, board)
    use <- bool.guard(dict.is_empty(tasks), Ok(level))
    use limited: Context <- read_from(asked(free))
    Ok(autonomy.ceiling(limited.autonomy))
  }
  let own = fn(root, owner: #(String, Option(String)), board) {
    case dict.get(chains, root) {
      Error(Nil) -> Ok(None)
      Ok(chain) -> {
        use limit <- result.map(
          limit(board, ceiling.of_chain(_, database, board, chain)),
        )
        let mode =
          dict.get(modes, root)
          |> option.from_result
          |> option.map(fn(held) { held.mode })
        let settings = settings_of(found, owner.0)
        Some(Own(limit:, settings:, mode:, program: set.contains(paid, root)))
      }
    }
  }
  use standings <- result.map(
    list.try_map(dict.to_list(payers), fn(pair) {
      let #(session, root) = pair
      use owner <- read_from(dict.get(owners, root))
      let board = option.unwrap(owner.1, "person/" <> owner.0)
      use limit <- result.try(
        limit(board, ceiling.of_session(_, database, session)),
      )
      use own <- result.map(own(root, owner, board))
      // A conversation that a key pays for is a program, which is not asked.
      let asks_critical =
        option.map(owner.1, team_asks(found, _))
        |> option.unwrap(False)
        && !set.contains(paid, root)
      #(session, Standing(limit:, own:, asks_critical:))
    }),
  )
  Standings(..found, conversations: dict.from_list(standings))
}

/// Work on no card for this team.
pub fn of_team(found: Standings, team: String) -> Standing {
  Standing(limits_of(found, team).board, None, team_asks(found, team))
}

fn team_asks(found: Standings, team: String) -> Bool {
  !set.contains(found.unasked, team)
}

/// Of this person in no conversation. No settings are kept for the key of a
/// team.
pub fn of_person(found: Standings, person: String) -> Standing {
  let own = case api_keys.key_of_principal(person) {
    Ok(_) -> None
    Error(_) -> Some(Own(Unlimited, settings_of(found, person), None, False))
  }
  Standing(Unlimited, own, False)
}

fn read_from(
  result: Result(value, error),
  next: fn(value) -> Result(answer, Unread),
) -> Result(answer, Unread) {
  result.replace_error(result, Unread) |> result.try(next)
}

fn limited(
  limits: Dict(String, Limits),
  one: #(String, Option(String), Level),
) -> Dict(String, Limits) {
  use before <- dict.upsert(limits, one.0)
  let Limits(board:, tasks:) =
    option.unwrap(before, Limits(Unlimited, dict.new()))
  case one.1 {
    None -> Limits(board: one.2, tasks:)
    Some(task) -> Limits(board:, tasks: dict.insert(tasks, task, one.2))
  }
}

fn limits_of(found: Standings, board: String) -> Limits {
  dict.get(found.limits, board)
  |> result.lazy_unwrap(fn() { Limits(Unlimited, dict.new()) })
}

fn settings_of(found: Standings, person: String) -> Settings {
  dict.get(found.settings, person)
  |> result.lazy_unwrap(autonomy_store.default_settings)
}

/// Each conversation with the one whose key and settings count for it: the
/// lead's for an executor, else itself.
fn payers(
  context: Context,
  conversations: List(String),
) -> Result(Dict(String, String), Unread) {
  use leads <- read_from(delegation.leads(context.database, conversations))
  list.try_map(conversations, fn(session) {
    use <- bool.guard(!dict.has_key(leads, session), Ok(#(session, session)))
    use root <- read_from(paying_session.of(context.database, session))
    Ok(#(session, root))
  })
  |> result.map(dict.from_list)
}

fn chains(
  context: Context,
  personal: Dict(String, #(String, Option(String))),
) -> Result(Dict(String, List(String)), Unread) {
  dict.to_list(personal)
  |> list.group(fn(one) { one.1.0 })
  |> dict.to_list
  |> list.try_map(fn(group) {
    let #(person, theirs) = group
    conversation_rule.chains(
      context.database,
      "person/" <> person,
      list.map(theirs, fn(one) { one.0 }),
    )
  })
  |> result.replace_error(Unread)
  |> result.map(list.fold(_, dict.new(), dict.merge))
}
