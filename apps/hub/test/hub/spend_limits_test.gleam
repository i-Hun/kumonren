//// The hub counts a model request for the owner of the conversation and their
//// teams, and every limit acts.

import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import hub/company
import hub/company_people
import hub/config.{Config}
import hub/context.{type Context, Context}
import hub/support
import models
import people
import pog
import rights
import usage

/// One call at its maximum: two input bytes and 1024 spare tokens at 1, 1000
/// output tokens at 2 microdollars.
const maximum_micro = 3039

/// A turn in a new conversation of this person.
fn turn_of(
  context: Context,
  database: pog.Connection,
  person: String,
) -> support.Turn {
  let new_id = support.fresh("s")
  let assert Ok(session) =
    rights.open_session(
      rights.postgres(database),
      person:,
      name: new_id,
      new_id:,
    )
  let question = "Compare " <> session
  let assert Ok(_) = context.accept_message(session, "r-1", question, person)
  let #(claim_key, body) = support.claim_until(context, question, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

fn ask(context: Context, turn: support.Turn) -> #(Int, String) {
  support.call(
    context,
    turn,
    turn.token,
    "model-calls",
    support.fresh("k"),
    support.model_body(support.model),
  )
}

fn limit(database: pog.Connection, account: String, limit_micro: Int) -> Nil {
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(database),
      account:,
      period: context.period,
      limit_micro: Some(limit_micro),
    )
  Nil
}

/// A provider that holds every reply until the test lets it go.
fn gated(arrived: Subject(Subject(Nil))) -> models.Provider {
  models.provider(fn(_) {
    let gate = process.new_subject()
    process.send(arrived, gate)
    let _ = process.receive(gate, within: 30_000)
    Ok(models.Answer(
      model: support.model,
      output: "synthetic output",
      input_tokens: 100,
      output_tokens: 10,
      cached_input_tokens: 0,
      cache_write_tokens: 0,
    ))
  })
}

fn take(subject: Subject(a), count: Int) -> List(a) {
  use _ <- list.map(list.repeat(Nil, count))
  let assert Ok(value) = process.receive(subject, within: 20_000)
  value
}

/// Money for three calls, ten turns at once, replies held until all ten were
/// decided.
fn three_of_ten(
  database: pog.Connection,
  account: String,
  person: String,
  refused: #(Int, String),
) -> Nil {
  let arrived = process.new_subject()
  let context = support.hub(database, Some(gated(arrived)))
  let turns =
    list.map(list.repeat(Nil, 10), fn(_) { turn_of(context, database, person) })
  limit(database, account, 3 * maximum_micro)

  let replies = process.new_subject()
  list.each(turns, fn(turn) {
    process.spawn(fn() { process.send(replies, ask(context, turn)) })
  })
  let gates = take(arrived, 3)
  assert take(replies, 7) == list.repeat(refused, 7)
  assert process.receive(arrived, within: 0) == Error(Nil)

  list.each(gates, process.send(_, Nil))
  let statuses = list.map(take(replies, 3), fn(reply) { reply.0 })
  assert statuses == [200, 200, 200]
}

pub fn a_person_limit_lets_exactly_its_money_through_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Pat").id
  three_of_ten(database, "person/" <> person, person, #(
    409,
    "{\"error\":\"person_limit_reached\"}",
  ))
}

pub fn a_team_limit_lets_exactly_its_money_through_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Tim").id
  use admin <- company_people.with_administrator(database)
  // In two teams, a request counts in both and either limit refuses it.
  let roomy = company_people.team_of(database, admin, person)
  let tight = company_people.team_of(database, admin, person)
  limit(database, "team/" <> roomy, 100 * maximum_micro)
  three_of_ten(database, "team/" <> tight, person, #(
    409,
    "{\"error\":\"team_limit_reached\"}",
  ))
  let assert Ok(spend) = usage.spend(database, usage.ByAccount)
  let requests = fn(key) {
    let assert [row] = list.filter(spend, fn(row) { row.key == key })
    int.to_string(row.requests)
  }
  assert requests("team/" <> roomy) == "3"
  assert requests("team/" <> tight) == "3"
  assert requests("person/" <> person) == "3"
}

/// A turn in a conversation that nobody opened in `rights`.
fn unowned(context: Context) -> support.Turn {
  let session = support.fresh("s")
  support.claimed(context, session)
}

pub fn a_conversation_without_an_owner_is_the_local_users_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider))
  let turn = unowned(context)
  // The limit of the local user is shared by every test: it must not stay.
  limit(database, "person/local", 0)
  let reply = ask(context, turn)
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(database),
      account: "person/local",
      period: context.period,
      limit_micro: None,
    )
  assert reply == #(409, "{\"error\":\"person_limit_reached\"}")
  assert support.count(sends) == 0
}

/// The API token stands for the local user also next to a company, and that
/// user's conversations have no owner row.
pub fn with_a_company_the_api_conversation_is_still_the_local_users_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let settings =
    people.Settings(
      issuer: "https://login.example",
      client_id: "id",
      client_secret: "secret",
      redirect_uri: "https://hub.example/auth/callback",
      scopes: [],
      params: [],
      required_claim: None,
      grant_secret: "grant",
    )
  let config =
    Config(
      ..support.configuration(),
      company: Some(company.Company(
        settings:,
        door: people.Everybody(first_administrator: None),
        scim: None,
      )),
    )
  let meter = context.build(database, config, Some(provider)).meter
  let context = Context(..support.hub(database, Some(provider)), meter:)
  let session = support.fresh("s")
  let turn = support.claimed(context, session)
  let assert #(200, _) = ask(context, turn)
  assert support.count(sends) == 1
  let assert Ok(spend) = usage.spend(database, usage.ByTurn)
  assert list.any(spend, fn(row) { row.key == turn.id })
}
