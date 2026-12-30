//// Stores a message of a person and opens its turn, in one transaction.

import agent_fence
import delegation
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/purpose
import hub/stored_model
import hub/wiki_extract
import hub/working_scope
import identity
import mattermost_rooms as rooms
import pog
import session_activity
import session_queue
import sessions
import storage
import task_assignments
import task_personal
import task_stuck
import trigger_wakes
import triggers
import wiki_collection

pub type Selection {
  /// Internal automation only.
  Operator
  /// Use the installation model, with one separate turn for each request.
  SharedThread
  Interactive(requested: Option(String))
  Scheduled(trigger_id: String, slot: Int)
  Board(task_id: String, origin: Int, starter: String)
  /// Use the conversation's model. Never open a new conversation.
  Wake(id: String)
  Notice(id: Int, origin: String)
  /// The notices of stuck cards that one message hands to the agent.
  Cards(notices: List(#(Int, String)), handed: List(Handed))
}

/// A block or a question of a card that the agent is given to decide.
pub type Handed {
  Handed(task_id: String, claim_no: Int, comment_id: String, reason: String)
}

/// Original private input, before file names are appended to the inbox body.
pub type Private {
  /// Only a new, authenticated first-party personal browser message can attest
  /// to its author. Retrying a previous message cannot do this.
  Private(person: String, name: String, text: String, first_party: Bool)
}

pub type Choice {
  Choice(
    model: Selection,
    agent: Option(fn(pog.Connection) -> Result(Nil, sessions.Refusal)),
    origin: Option(Private),
  )
  Automation(model: Selection)
  /// As `Automation`. `told` gets the number of the stored message in the same
  /// transaction.
  Report(
    model: Selection,
    told: fn(pog.Connection, Int) -> Result(Nil, sessions.Refusal),
  )
  Task(
    model: Selection,
    frozen: Option(String),
    key: String,
    bind: fn(pog.Connection, String, Int) -> Result(Nil, sessions.Refusal),
  )
}

/// Commit the choice, receipt and scheduling together. A correction already
/// has a target. A replay checks the model but never selects another agent.
pub fn accept(
  database: pog.Connection,
  operator: String,
  available: List(String),
  session_id: String,
  request_key: String,
  text: String,
  sandbox_name: String,
  choice: Choice,
) -> Result(sessions.Receipt, sessions.Refusal) {
  use transaction <- storage.transaction(database, failed)
  // A live voice conversation cannot take private input from other surfaces.
  use _ <- result.try({
    use <- bool.guard(
      choice.model == SharedThread || !string.starts_with(session_id, "call-"),
      Ok(Nil),
    )
    use mark <- result.try(
      rooms.mark_of(transaction, session_id)
      |> result.replace_error(sessions.TryAgain),
    )
    case option.map(mark, fn(mark) { string.starts_with(mark.root, "call-") }) {
      Some(True) -> Error(sessions.TurnStopped)
      Some(False) | None -> Ok(Nil)
    }
  })
  let #(automated, agent, private_input) = case choice {
    Choice(agent:, origin:, ..) -> #(False, agent, origin)
    Automation(_) | Report(..) | Task(..) -> #(True, None, None)
  }
  let #(messages, turns) = case choice.model == SharedThread {
    True -> session_queue.inbox(transaction)
    False -> sessions.in_transaction(transaction, automated)
  }
  use receipt <- result.try(sessions.accept_message(
    messages,
    session_id:,
    request_key:,
    text:,
    sandbox_name:,
  ))
  let first = receipt == sessions.Accepted(1)
  // Acceptance locks or creates the session. Roll back a creation if erasure
  // won the race, without a separate read before the inbox transaction.
  let select = fn(requested, read) {
    sessions.select_model(
      transaction,
      session_id,
      first,
      requested,
      read,
      available,
    )
  }
  use _ <- result.try(case choice {
    // Only the opening sets the conversation model. Further cycles check the
    // attempt, leaving any change the member made for their own messages.
    Task(frozen:, ..) ->
      case receipt, frozen {
        sessions.Replayed(..), _ -> Ok(Nil)
        sessions.Accepted(..), None -> Error(sessions.ModelNotSelected)
        sessions.Accepted(..), Some(_) -> select(frozen, fn() { Ok(frozen) })
      }
    Choice(model:, ..) | Automation(model:) | Report(model:, ..) -> {
      use requested <- result.try(case model, first {
        Wake(_), True | Notice(..), True | Cards(..), True ->
          Error(sessions.UnknownSession)
        Operator, True | SharedThread, True | Board(..), True ->
          Ok(Some(operator))
        Scheduled(..), True ->
          purpose.scheduled(transaction, session_id, operator)
          |> result.map(Some)
        Operator, False
        | SharedThread, False
        | Scheduled(..), False
        | Board(..), False
        | Wake(_), False
        | Notice(..), False
        | Cards(..), False
        -> Ok(None)
        Interactive(requested), True ->
          purpose.open_chat(transaction, session_id, requested, available)
        Interactive(requested), False -> Ok(requested)
      })
      select(requested, fn() { stored_model.read(transaction, session_id) })
    }
  })
  use _ <- result.try(case receipt, agent {
    sessions.Accepted(..), Some(choose) -> choose(transaction)
    sessions.Replayed(..), _ | sessions.Accepted(..), None -> Ok(Nil)
  })
  // All senders, including automation and retries, see the committed choice.
  // A refusal rolls back both the inbox write and a first choice.
  use _ <- result.try(admit(transaction, session_id))
  // A worker can have fetched its run before both quarantine and release.
  use _ <- result.try(check_work(transaction, session_id, choice.model))
  use Nil <- result.try(case receipt, private_input {
    sessions.Accepted(sequence:), Some(origin) ->
      keep_input(transaction, session_id, sequence, origin)
    sessions.Replayed(..), _ | sessions.Accepted(..), None -> Ok(Nil)
  })
  // The handle returned before dispatch must survive recovery of a missing
  // opening. A person's message never receives the reserved attempt id.
  use reserved <- result.try(case choice.model, first {
    Board(_, 1, _), True ->
      delegation.initial(transaction, session_id) |> result.map_error(failed)
    Board(..), _
    | Operator, _
    | SharedThread, _
    | Interactive(_), _
    | Wake(_), _
    | Notice(..), _
    | Cards(..), _
    | Scheduled(..), _
    -> Ok(None)
  })
  use opened <- result.try(sessions.open_turn(
    turns,
    turn_id: option.lazy_unwrap(reserved, new_turn_id),
    session_id:,
    message_sequence: receipt.sequence,
  ))
  case choice {
    Task(frozen:, key:, bind:, ..) if key == request_key -> {
      let targeted = case opened {
        sessions.AlreadyOpen(_) -> True
        sessions.Queued | sessions.Opened(_) -> False
      }
      // A replay of Start must not move a later goal cycle back to turn one.
      use <- bool.guard(targeted && receipt == sessions.Replayed(1), Ok(Nil))
      // A private turn can win the session lock and turn this cycle into a
      // correction. Do not send the work to a different model in that turn.
      use _ <- result.try(case receipt {
        sessions.Accepted(_) if targeted -> {
          use current <- result.try(sessions.session_model(
            transaction,
            session_id,
          ))
          use <- bool.guard(current != frozen, Error(sessions.OtherModel))
          Ok(Nil)
        }
        sessions.Accepted(_) | sessions.Replayed(_) -> Ok(Nil)
      })
      bind(transaction, session_id, receipt.sequence)
    }
    Report(told:, ..) -> told(transaction, receipt.sequence)
    Task(..) | Choice(..) | Automation(_) -> Ok(Nil)
  }
  |> result.replace(receipt)
}

fn keep_input(
  tx: pog.Connection,
  session_id: String,
  sequence: Int,
  origin: Private,
) -> Result(Nil, sessions.Refusal) {
  use Nil <- result.try(case origin.first_party {
    True -> {
      // Attachment-only messages have no typed prefix in their inbox body.
      let bytes = case string.trim(origin.text) {
        "" -> 0
        _ -> bit_array.from_string(origin.text) |> bit_array.byte_size
      }
      session_activity.mark_personal_chat(
        tx,
        session_id:,
        sequence:,
        author: origin.person,
        bytes:,
      )
      |> result.map_error(failed)
    }
    False -> Ok(Nil)
  })
  use <- bool.guard(!wiki_extract.safe(origin.text), Ok(Nil))
  wiki_collection.message(
    tx,
    origin.person,
    session_id,
    origin.name,
    sequence,
    origin.text,
  )
  |> result.map_error(failed)
}

fn check_work(
  tx: pog.Connection,
  session: String,
  selection: Selection,
) -> Result(Nil, sessions.Refusal) {
  case selection {
    Board(task_id, origin, starter) -> {
      use stopped <- result.try(
        task_assignments.attempt_stopped(tx, task_id, origin, starter)
        |> result.map_error(failed),
      )
      use <- bool.guard(stopped, Error(sessions.AgentQuarantined))
      Ok(Nil)
    }
    // The report callback records admission under this same lock. A pause or
    // revision can then stop the run only if the inbox transaction did not win.
    Scheduled(id, slot) -> still_open(triggers.still_due(tx, id, slot))
    Wake(id) -> still_open(trigger_wakes.open_for_delivery(tx, id))
    Notice(id, origin) ->
      still_open(task_personal.deliver(tx, id, session, origin))
    // All or nothing: a notice that another hub took ends the whole message.
    Cards(notices, handed) -> {
      use _ <- result.try(
        list.try_each(notices, fn(notice) {
          still_open(task_personal.deliver(tx, notice.0, session, notice.1))
        }),
      )
      list.try_each(handed, fn(card) {
        task_stuck.hand_over(
          tx,
          card.task_id,
          card.claim_no,
          card.comment_id,
          card.reason,
        )
        |> result.map_error(failed)
      })
    }
    Operator | SharedThread | Interactive(_) -> Ok(Nil)
  }
}

fn still_open(
  open: Result(Bool, storage.Failure),
) -> Result(Nil, sessions.Refusal) {
  use current <- result.try(result.map_error(open, failed))
  use <- bool.guard(!current, Error(sessions.TurnStopped))
  Ok(Nil)
}

/// Both a new opening and final delivery of a written-agent claim take the
/// shared fence while holding the session lock.
pub fn admit(
  transaction: pog.Connection,
  session_id: String,
) -> Result(Nil, sessions.Refusal) {
  case agent_fence.admit(transaction, session_id) {
    Ok(True) -> working_scope.admit(transaction, session_id)
    Ok(False) -> Error(sessions.AgentQuarantined)
    Error(failure) -> Error(failed(failure))
  }
}

pub fn failed(failure: storage.Failure) -> sessions.Refusal {
  case failure {
    storage.Unavailable -> sessions.TryAgain
    storage.Constraint(name) -> sessions.StoreDefect(name)
    storage.Defect(detail) -> sessions.StoreDefect(detail)
  }
}

/// Wakes and scheduled runs retry only transient failures. A quarantine
/// also pauses the schedule, so no later tick retries the same work.
pub type AutomationFailure {
  Retry
  Pause(code: String)
  Refuse(code: String)
}

pub fn not_accepted(reason: sessions.Refusal) -> AutomationFailure {
  case reason {
    sessions.TryAgain -> Retry
    sessions.TurnStopped -> Refuse("stopped")
    sessions.AgentQuarantined -> Pause("agent_quarantined")
    sessions.InvalidSessionId
    | sessions.InvalidRequestKey
    | sessions.InvalidTurnId
    | sessions.InvalidClaimKey
    | sessions.InvalidCode
    | sessions.InvalidSandboxName
    | sessions.InvalidClaimNumber
    | sessions.InvalidLease
    | sessions.InvalidSequence
    | sessions.EmptyText
    | sessions.EmptyAnswer
    | sessions.NullCharacter
    | sessions.TextTooLong(..)
    | sessions.RequestKeyReused
    | sessions.ModelNotSelected
    | sessions.OtherModel
    | sessions.ModelUnavailable
    | sessions.TurnIdReused
    | sessions.UnknownMessage
    | sessions.UnknownTurn
    | sessions.UnknownSession
    | sessions.NotClaimed
    | sessions.ClaimLost
    | sessions.TurnFinished
    | sessions.StopNotRequested
    | sessions.ClaimFinished
    | sessions.StoreDefect(..) -> Refuse("not_accepted")
  }
}

pub fn new_turn_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// Recheck a written agent under the claim lock before handing out a token.
pub fn admit_claim(
  database: pog.Connection,
  grant: identity.Grant,
) -> Result(Nil, sessions.Refusal) {
  use tx <- storage.transaction(database, failed)
  use _ <- result.try(sessions.lock_claim(
    tx,
    grant.session_id,
    grant.turn_id,
    grant.claim_number,
  ))
  admit(tx, grant.session_id)
}
