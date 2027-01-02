//// A preview reads the settings of many conversations at once. Each of them
//// gets what a call of it gets.

import api_keys
import autonomy_ceiling
import autonomy_store
import delegation
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/autonomy
import hub/call_standing
import hub/ceiling
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/person_calls
import hub/policy_decision.{Policy}
import hub/stuck_support.{type Owner} as board
import hub/support
import person_autonomy.{type Level, ReadOnly, ReversibleOnly, Yolo}
import pog
import storage
import task_threads

/// What a call of each conversation gets, asked for one by one.
fn one_by_one(
  context: Context,
  sessions: List(String),
) -> List(#(person_calls.Governed, autonomy.Autonomy)) {
  use session <- list.map(sessions)
  let assert Ok(governed) = person_calls.of(context, session)
  let assert Ok(limited) =
    ceiling.of_session(context, context.database, session)
  let governed = case governed {
    person_calls.ByPerson(resolved:, ..) ->
      person_calls.ByPerson(resolved, None)
    person_calls.ByProgram(..) | person_calls.ByLevel(..) -> governed
  }
  #(governed, limited.autonomy)
}

fn at_once(
  context: Context,
  sessions: List(String),
) -> List(#(person_calls.Governed, autonomy.Autonomy)) {
  let assert Ok(found) =
    call_standing.read(context, people: [], conversations: sessions)
  use session <- list.map(sessions)
  let assert Ok(standing) = dict.get(found.conversations, session)
  let #(governed, policy) =
    policy_decision.governed(Policy(context.autonomy, [], None), standing)
  #(governed, policy.autonomy)
}

fn limit(owner: Owner, task: Option(String), level: Level) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(owner.context.database, fn(failure) {
      failure
    })
    autonomy_ceiling.set(tx, board: "person/" <> owner.id, task:, level:)
  }
  Nil
}

/// A conversation whose bill goes to a key of its person.
fn paid(database: pog.Connection, person: String, session: String) -> Nil {
  use statement <- list.each([
    "insert into api_keys.program_key
       (id, digest, owner, request_key, name, expires_at)
     select substr(md5($1), 1, 16), md5($1) || md5($2), 'person/' || $2, $1,
       'key', now() + interval '1 day'",
    "insert into api_keys.session (session_id, key_id)
     select $1, substr(md5($1), 1, 16) where $2 <> ''",
  ])
  let assert Ok(_) =
    pog.query(statement)
    |> pog.parameter(pog.text(session))
    |> pog.parameter(pog.text(person))
    |> pog.execute(database)
  Nil
}

pub fn many_conversations_get_what_each_gets_alone_test() -> Nil {
  use owner <- board.with_newcomer
  let context = Context(..owner.context, autonomy: autonomy.Full)
  let owner = board.Owner(..owner, context:)
  let database = context.database
  let open = fn() {
    let name = support.fresh("c")
    let assert Ok(session) = context.conversations.open(owner.id, name, name)
    session
  }
  let #(plain, careful, by_key) = #(open(), open(), open())
  let assert Ok(Nil) =
    autonomy_store.set_conversation(
      database,
      owner.id,
      careful,
      Some(person_autonomy.Conversation(person_autonomy.AskAboutAll, None)),
    )
  paid(database, owner.id, by_key)
  let assert Ok(Some(_)) = api_keys.payer(database, session_id: by_key)
  use admin <- company_people.with_administrator(database)
  let team = company_people.team_of(database, admin, owner.id)
  let name = support.fresh("t")
  let assert Ok(of_team) =
    context.conversations.open_team(owner.id, team, name, name)

  // A card that a conversation in Yolo mode made, and a part that its run
  // split off.
  let title = support.fresh("first")
  let #(_, ids) = board.made(owner, [title])
  let assert [card] = ids
  board.conversation_mode(owner, card, person_autonomy.Chosen(Yolo))
  let turn = turns.take(context, title).0
  let assert Ok([run]) =
    task_threads.sessions_of(database, "person/" <> owner.id, card)
  let part = support.fresh("Part")
  let arguments =
    turns.arguments([turns.part(part, "")], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let assert #(200, _) = turns.call(context, turn, arguments)
  let _ = turns.take(context, part)
  let assert Ok(Some(executor)) =
    delegation.executor(
      database,
      delegation.task_id(turn.id, "split", 0),
      turn.id,
    )

  let sessions = [
    plain,
    careful,
    by_key,
    of_team,
    run,
    executor,
    support.fresh("nobody"),
  ]
  let agree = fn() {
    use level <- list.map([
      autonomy.Full,
      autonomy.Critical,
      autonomy.Reversible,
      autonomy.Read,
    ])
    let context = Context(..context, autonomy: level)
    let alone = one_by_one(context, sessions)
    assert at_once(context, sessions) == alone
    list.unique(alone) |> list.length
  }
  // The conversations differ, or this would compare nothing.
  let assert [free, ..] = agree()
  assert free >= 4
  // What the person chose counts for their key too.
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
    autonomy_store.choose_mode(tx, owner.id, person_autonomy.Limited)
  }
  let assert Ok(chosen) = person_calls.of(context, by_key)
  assert person_calls.asks_send(chosen)
  let _ = agree()
  limit(owner, Some(card), ReversibleOnly)
  let _ = agree()
  limit(owner, None, ReadOnly)
  let _ = agree()
  Nil
}
