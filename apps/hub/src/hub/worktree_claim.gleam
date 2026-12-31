//// Eligible turns carry the conversation's routing key, even when they
//// cannot select a checkout. Only a first-party personal opening may switch.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/reply
import identity.{type Grant}
import rights.{type SessionRight}
import session_activity
import task_goals
import task_threads
import wisp.{type Response}

type Unread {
  Unread
}

pub fn of_claim(
  context: Context,
  grant: Grant,
  right: SessionRight,
  question: String,
  home: String,
  eligible eligible: Bool,
  may_switch may_switch: Bool,
  next next: fn(List(#(String, Json)), Bool) -> Response,
) -> Response {
  let personal =
    right.team == None
    && grant.written_agent == None
    && grant.agent == "personal"
    && home != "card"
    && home != "one_turn"
  case eligible && personal {
    False -> next([], False)
    True -> {
      let requested = case may_switch {
        True -> command(context, grant, right.person, question)
        False -> Ok(None)
      }
      case requested {
        Error(Unread) -> reply.problem("try_again", 503)
        Ok(command) -> {
          let key =
            crypto.hash(crypto.Sha256, <<
              "conversation-worktree/":utf8,
              grant.session_id:utf8,
            >>)
            |> bit_array.base16_encode
            |> string.lowercase
          next(
            [
              #(
                "worktree",
                json.object([
                  #("conversation", json.string(key)),
                  #("command", json.nullable(command, json.string)),
                ]),
              ),
            ],
            option.is_some(command),
          )
        }
      }
    }
  }
}

fn command(
  context: Context,
  grant: Grant,
  person: String,
  question: String,
) -> Result(Option(String), Unread) {
  use <- bool.guard(!candidate(question), Ok(None))
  use opening <- result.try(
    session_activity.personal_opening(context.database, grant.turn_id, person)
    |> result.replace_error(Unread),
  )
  use <- bool.guard(opening != Some(question), Ok(None))
  use runs <- result.try(
    task_threads.active(context.database, grant.turn_id)
    |> result.replace_error(Unread),
  )
  use <- bool.guard(runs != [], Ok(None))
  use goal <- result.map(
    task_goals.latest_in(
      task_goals.postgres(context.database),
      grant.session_id,
    )
    |> result.replace_error(Unread),
  )
  case goal {
    None -> opening
    Some(_) -> None
  }
}

// Leave exact argument validation to the engine, including a missing argument,
// but don't treat a longer slash token as a command.
fn candidate(text: String) -> Bool {
  case text {
    "/worktree" <> rest -> rest == "" || string.trim_start(rest) != rest
    _ -> False
  }
}
