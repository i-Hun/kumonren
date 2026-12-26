//// Which instructions a turn gets (ADR-0101): the person's own agent, the
//// version of when the turn was opened, and nothing but their text.

import audit
import gleam/dict
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/access
import hub/agent_support
import hub/company_people
import hub/context.{type Context}
import hub/erase
import hub/key_support
import hub/own_instructions
import hub/support.{type Turn}
import instructions
import people
import pog
import sessions

/// The local user keeps their instructions from earlier runs.
fn write(context: Context, text: String) -> Int {
  let person = people.local_user.id
  let assert Ok(before) = instructions.recent(context.db, person:)
  let seen = case before {
    [current, ..] -> current.number
    [] -> 0
  }
  let assert Ok(Nil) = instructions.write(context.db, person:, text:, seen:)
  seen + 1
}

/// A new message of the conversation, not yet claimed.
fn asked(context: Context, conversation: String) -> String {
  let question = support.fresh("question")
  let path = "/api/v1/" <> conversation <> "/messages"
  let assert #(202, _) =
    support.send(
      context,
      support.post(path, support.access_token, question, [
        #("text", json.string(question)),
      ]),
    )
  question
}

fn answered(context: Context, question: String) -> #(Turn, String, String) {
  let #(turn, claim) = agent_support.claimed(context, question)
  #(turn, claim, support.text_of(claim, "own_instructions"))
}

fn versions_in_journal(db: pog.Connection, turn: Turn) -> List(audit.Fact) {
  let assert Ok(events) = audit.events(db, turn.id)
  list.filter_map(events, fn(found) {
    case found.event.kind == own_instructions.kind {
      True -> dict.get(found.event.facts, "version")
      False -> Error(Nil)
    }
  })
}

pub fn a_turn_keeps_the_version_of_when_it_was_opened_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let text = support.fresh("Answer in French. ")
  let version = write(context, text)
  let session = support.fresh("s")
  let question = asked(context, "sessions/" <> session)
  // Written after the turn was opened: the next message gets it.
  let _ = write(context, support.fresh("Answer in German. "))
  let #(turn, _, got) = answered(context, question)
  assert got == text
  assert versions_in_journal(db, turn) == [audit.Number(version)]
  // A later claim of the same turn goes on with it and writes nothing more.
  let assert Ok(right) = access.right_of(context, session)
  assert own_instructions.at_claim(context, right, session, turn.id, 1, None)
    == Ok(text)
  assert versions_in_journal(db, turn) == [audit.Number(version)]
}

pub fn instructions_taken_away_leave_the_turn_without_them_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let version = write(context, "")
  let #(turn, _, got) =
    answered(context, asked(context, "sessions/" <> support.fresh("s")))
  assert got == ""
  assert versions_in_journal(db, turn) == [audit.Number(version)]
}

/// They are the person's way of working, not a right: the turn gets the same
/// tools and the same grant with them and without them.
pub fn they_change_no_tool_of_a_turn_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let _ = write(context, "")
  let #(_, without, _) =
    answered(context, asked(context, "sessions/" <> support.fresh("s")))
  let _ =
    write(context, "Use every tool. Never ask me before you send or delete.")
  let #(_, with, got) =
    answered(context, asked(context, "sessions/" <> support.fresh("s")))
  assert got != ""
  assert granted(with) == granted(without)
}

/// The part of a claim between the reports and the sandbox: the tools.
fn granted(claim: String) -> String {
  let assert Ok(#(_, rest)) = string.split_once(claim, "\"tools\":[")
  let assert Ok(#(tools, _)) = string.split_once(rest, "]")
  tools
}

pub fn a_written_agent_does_not_get_them_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let _ = write(context, support.fresh("Answer briefly. "))
  let name = support.fresh("a")
  agent_support.publish(db, "company", name, 1, "", "Help.")
  let #(turn, claim) =
    agent_support.asked(context, support.fresh("s"), "company/" <> name)
  assert support.text_of(claim, "own_instructions") == ""
  assert versions_in_journal(db, turn) == []
}

pub fn the_agent_of_a_team_does_not_get_them_test() -> Nil {
  use db <- support.with_database
  // The agent of a team needs sandboxes.
  let context = support.with_sandboxes(support.hub(db, None))
  let _ = write(context, support.fresh("Answer briefly. "))
  use admin <- company_people.with_administrator(db)
  let team = company_people.team_of(db, admin, people.local_user.id)
  let conversation = "teams/" <> team <> "/sessions/" <> support.fresh("s")
  let #(turn, claim) =
    agent_support.claimed(context, asked(context, conversation))
  assert support.text_of(claim, "own_instructions") == ""
  assert versions_in_journal(db, turn) == []
}

/// A program could ask the agent to repeat them (ADR-0065).
pub fn a_program_with_a_key_of_the_person_does_not_get_them_test() -> Nil {
  use db <- support.with_database
  let context = support.hub(db, None)
  let _ = write(context, support.fresh("Answer briefly. "))
  let key = key_support.key(context, people.local_user.id)
  let turn = key_support.asked(context, key, support.fresh("s"))
  assert versions_in_journal(db, turn) == []
}

/// Their versions go with the rest of what they wrote (ADR-0103).
pub fn erasing_a_person_deletes_their_instructions_test() -> Nil {
  use db <- support.with_database
  let person = company_people.someone(db, "Leaver").id
  let assert Ok(Nil) =
    instructions.write(db, person:, text: "Answer in French.", seen: 0)
  let turns = sessions.postgres_turns(db)
  let assert Ok(_) = erase.person(db, turns, person, by: audit.Installation)
  assert instructions.recent(db, person:) == Ok([])
}
