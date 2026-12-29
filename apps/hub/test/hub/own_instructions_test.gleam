//// Which instructions a turn gets: the person's own agent, the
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
import hub/delegation_support
import hub/erase
import hub/key_support
import hub/own_instructions
import hub/stuck_support
import hub/support.{type Turn}
import instructions
import people
import pog
import sessions

/// The local user keeps their instructions from earlier runs.
fn write(context: Context, text: String) -> Int {
  let person = people.local_user.id
  let assert Ok(before) = instructions.recent(context.database, person:)
  let seen = case before {
    [current, ..] -> current.number
    [] -> 0
  }
  let assert Ok(Nil) =
    instructions.write(context.database, person:, text:, seen:)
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

fn versions_in_journal(
  database: pog.Connection,
  turn: Turn,
) -> List(audit.Fact) {
  let assert Ok(events) = audit.events(database, turn.id)
  list.filter_map(events, fn(found) {
    case found.event.kind == own_instructions.kind {
      True -> dict.get(found.event.facts, "version")
      False -> Error(Nil)
    }
  })
}

pub fn a_turn_keeps_the_version_of_when_it_was_opened_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let text = support.fresh("Answer in French. ")
  let version = write(context, text)
  let session = support.fresh("s")
  let question = asked(context, "sessions/" <> session)
  // Written after the turn was opened: the next message gets it.
  let _ = write(context, support.fresh("Answer in German. "))
  let #(turn, _, got) = answered(context, question)
  assert got == text
  assert versions_in_journal(database, turn) == [audit.Number(version)]
  // A later claim of the same turn goes on with it and writes nothing more.
  let assert Ok(right) = access.right_of(context, session)
  assert own_instructions.at_claim(context, right, session, turn.id, 1, None)
    == Ok(text)
  assert versions_in_journal(database, turn) == [audit.Number(version)]
}

pub fn instructions_taken_away_leave_the_turn_without_them_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let version = write(context, "")
  let #(turn, _, got) =
    answered(context, asked(context, "sessions/" <> support.fresh("s")))
  assert got == ""
  assert versions_in_journal(database, turn) == [audit.Number(version)]
}

/// They are the person's way of working, not a right: the turn gets the same
/// tools and the same grant with them and without them.
pub fn they_change_no_tool_of_a_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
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
  use database <- support.with_database
  let context = support.hub(database, None)
  let _ = write(context, support.fresh("Answer briefly. "))
  let name = support.fresh("a")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let #(turn, claim) =
    agent_support.asked(context, support.fresh("s"), "company/" <> name)
  assert support.text_of(claim, "own_instructions") == ""
  assert versions_in_journal(database, turn) == []
}

pub fn the_agent_of_a_team_does_not_get_them_test() -> Nil {
  use database <- support.with_database
  // The agent of a team needs sandboxes.
  let context = support.with_sandboxes(support.hub(database, None))
  let _ = write(context, support.fresh("Answer briefly. "))
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, people.local_user.id)
  let conversation = "teams/" <> team <> "/sessions/" <> support.fresh("s")
  let #(turn, claim) =
    agent_support.claimed(context, asked(context, conversation))
  assert support.text_of(claim, "own_instructions") == ""
  assert versions_in_journal(database, turn) == []
}

/// A run of a card of the person's own board is work of their own agent.
pub fn a_run_of_a_personal_card_gets_them_test() -> Nil {
  use owner <- stuck_support.with_owner
  let text = support.fresh("Answer in French. ")
  let assert Ok(Nil) =
    instructions.write(owner.context.database, person: owner.id, text:, seen: 0)
  let title = support.fresh("Card")
  let _ = stuck_support.made(owner, [title])
  let #(turn, claim) = delegation_support.take(owner.context, title)
  assert support.text_of(claim, "own_instructions") == text
  delegation_support.finish(owner.context, turn, "Done")
}

/// A program could ask the agent to repeat them.
pub fn a_program_with_a_key_of_the_person_does_not_get_them_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let _ = write(context, support.fresh("Answer briefly. "))
  let key = key_support.key(context, people.local_user.id)
  let turn = key_support.asked(context, key, support.fresh("s"))
  assert versions_in_journal(database, turn) == []
}

/// Their versions go with the rest of what they wrote.
pub fn erasing_a_person_deletes_their_instructions_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Leaver").id
  let assert Ok(Nil) =
    instructions.write(database, person:, text: "Answer in French.", seen: 0)
  let turns = sessions.postgres_turns(database)
  let assert Ok(_) =
    erase.person(database, turns, person, by: audit.Installation)
  assert instructions.recent(database, person:) == Ok([])
}
