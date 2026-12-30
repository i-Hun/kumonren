//// Written stop authorization is scoped to one room and its authenticated call.

import gleam/bool
import gleam/erlang/process.{type Selector, type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import hub/mattermost/calls/api.{type Roster}
import hub/mattermost/calls/exchange.{type Refused, Refused}

// Match the maximum Calls roster size. At most one batch is in flight.
const max_pending = 32

pub opaque type Decision {
  Allowed
  Denied
}

pub opaque type Checker {
  Checker(
    requester: String,
    worker: actor.Started(Subject(List(String))),
    decisions: Subject(Decision),
    pending: Option(List(String)),
  )
}

pub fn start(
  requester: String,
  snapshot: fn() -> Result(Roster, Refused),
) -> Result(Checker, Refused) {
  let decisions = process.new_subject()
  use worker <- result.map(
    actor.new(Nil)
    |> actor.on_message(fn(_, users) {
      let decision = case snapshot() {
        Ok(roster) ->
          case
            list.any(roster.participants, fn(member) {
              member.human && list.contains(users, member.user)
            })
          {
            True -> Allowed
            False -> Denied
          }
        Error(Refused) -> Denied
      }
      process.send(decisions, decision)
      actor.continue(Nil)
    })
    |> actor.start
    |> result.replace_error(Refused),
  )
  Checker(requester:, worker:, decisions:, pending: None)
}

pub fn listen(
  selector: Selector(a),
  checker: Checker,
  map: fn(Decision) -> a,
) -> Selector(a) {
  process.select_map(selector, checker.decisions, map)
}

pub fn request(checker: Checker, user: String) -> Result(Checker, Refused) {
  use <- bool.guard(user == checker.requester, Error(Refused))
  case checker.pending {
    None -> Ok(check(checker, [user]))
    Some(users) -> {
      use <- bool.guard(
        list.length(users) >= max_pending || list.contains(users, user),
        Ok(checker),
      )
      Ok(Checker(..checker, pending: Some([user, ..users])))
    }
  }
}

pub fn resolve(
  checker: Checker,
  decision: Decision,
) -> Result(Checker, Refused) {
  case decision, checker.pending {
    Allowed, _ -> Error(Refused)
    Denied, Some([_, ..] as users) -> Ok(check(checker, users))
    Denied, Some([]) | Denied, None -> Ok(Checker(..checker, pending: None))
  }
}

fn check(checker: Checker, users: List(String)) -> Checker {
  process.send(checker.worker.data, users)
  Checker(..checker, pending: Some([]))
}

pub fn close(checker: Checker) -> Nil {
  // Cancel even a lookup in progress. The link keeps the checker from
  // outliving an abnormal room exit; its reply subject never leaves the room.
  process.unlink(checker.worker.pid)
  process.kill(checker.worker.pid)
}
