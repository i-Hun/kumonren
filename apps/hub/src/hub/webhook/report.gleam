//// Tells the program of a key what became of its turns, the address of a person
//// what became of the turns of their conversations, and the programs of the keys
//// of a team how the cards of its board went, in the transaction of the change.

import api_keys
import delegation
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import people
import pog
import rights
import sessions
import storage.{type Failure}
import tasks
import webhooks

/// For `sessions.postgres_turns_telling`.
pub fn ended(
  transaction: pog.Connection,
  session_id: String,
  turn_id: String,
  ending: sessions.Ending,
) -> Result(Nil, Failure) {
  let state = case ending {
    sessions.EndedDone -> webhooks.Done
    sessions.EndedFailed -> webhooks.Failed
    sessions.EndedStopped -> webhooks.Stopped
  }
  tell(transaction, session_id, turn_id, state)
}

/// The agent has asked its person something.
pub fn waits(
  transaction: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, Failure) {
  tell(transaction, session_id, turn_id, webhooks.WaitsForPerson)
}

/// For `tasks.postgres_telling`. Only the keys that belong to the team hear of
/// its board: each is a member of it. A person's key, also one for the agent of
/// the team, opens its own conversations and nothing of the board.
pub fn card(
  transaction: pog.Connection,
  board_id: String,
  task_id: String,
  revision: Int,
  reached: tasks.Reached,
) -> Result(Nil, Failure) {
  let state = case reached {
    tasks.ReachedDone -> webhooks.CardDone
    tasks.ReachedReview -> webhooks.CardInReview
    tasks.ReachedBlocked -> webhooks.CardBlocked
  }
  case board_id {
    "team/" <> team -> {
      use keys <- result.try(
        api_keys.of_owners(transaction, [api_keys.Team(team)])
        |> result.map_error(no_keys),
      )
      // Each notice locks the address of its key: in one order, so that two
      // cards at once never wait for each other.
      keys
      |> list.filter(fn(listed) { listed.state == api_keys.Works })
      |> list.map(fn(listed) { listed.key.id })
      |> list.sort(string.compare)
      |> list.try_each(fn(key_id) {
        webhooks.add_card(
          transaction,
          key_id:,
          team:,
          task_id:,
          revision:,
          state:,
        )
      })
    }
    // The board of a person's agent is their own list.
    _ -> Ok(Nil)
  }
}

fn no_keys(trouble: api_keys.Trouble) -> Failure {
  case trouble {
    api_keys.TryAgain -> storage.Unavailable
    api_keys.Failed(detail:) -> storage.Defect(detail)
  }
}

/// The key of the conversation first, then its owner: two turns that end at once
/// lock the two addresses in one order.
fn tell(
  transaction: pog.Connection,
  session_id: String,
  turn_id: String,
  state: webhooks.State,
) -> Result(Nil, Failure) {
  use Nil <- result.try(tell_key(transaction, session_id, turn_id, state))
  tell_owner(transaction, session_id, turn_id, state)
}

fn tell_key(
  transaction: pog.Connection,
  session_id: String,
  turn_id: String,
  state: webhooks.State,
) -> Result(Nil, Failure) {
  use payer <- result.try(
    api_keys.payer(transaction, session_id:) |> result.map_error(no_keys),
  )
  case payer {
    None -> Ok(Nil)
    Some(api_keys.Payer(key_id:, ..)) -> {
      use name <- result.try(name_of(transaction, session_id))
      let conversation = api_keys.own_name(key_id, name)
      webhooks.add(
        transaction,
        owner: key_id,
        turn_id:,
        conversation:,
        team: None,
        state:,
      )
    }
  }
}

/// The person hears only of what they may still open: the conversation with the
/// agent of a team that they have left is closed to them. A part that a turn
/// split off is no conversation of theirs: the turn of the lead tells them.
fn tell_owner(
  transaction: pog.Connection,
  session_id: String,
  turn_id: String,
  state: webhooks.State,
) -> Result(Nil, Failure) {
  use right <- result.try(
    rights.session_right(
      rights.in_transaction(transaction),
      session_id:,
      otherwise: people.local_user.id,
    )
    |> result.map_error(no_rights),
  )
  let owner = webhooks.person_owner(right.person)
  use address <- result.try(webhooks.address(transaction, owner:))
  use <- bool.guard(address == None, Ok(Nil))
  let open = case right.team {
    Some(team) -> list.contains(right.scopes, team)
    None -> True
  }
  use <- bool.guard(!open, Ok(Nil))
  use split <- result.try(delegation.of_part(transaction, session_id))
  use <- bool.guard(split != None, Ok(Nil))
  use conversation <- result.try(name_of(transaction, session_id))
  let team = option.map(right.team, string.replace(_, "team/", ""))
  webhooks.add(transaction, owner:, turn_id:, conversation:, team:, state:)
}

/// The name that the owner knows the conversation by. The local user names a
/// session by its id, and `rights` does not know it.
fn name_of(
  transaction: pog.Connection,
  session_id: String,
) -> Result(String, Failure) {
  rights.session_name(transaction, session_id:)
  |> result.map(option.unwrap(_, session_id))
  |> result.map_error(no_rights)
}

fn no_rights(refusal: rights.Refusal) -> Failure {
  case refusal == rights.TryAgain {
    True -> storage.Unavailable
    False -> storage.Defect(string.inspect(refusal))
  }
}
