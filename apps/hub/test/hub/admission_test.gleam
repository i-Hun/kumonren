//// Who may enter a company, and its first administrator, through the routes.

import audit
import gleam/erlang/process
import gleam/http/response
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/action_log_support as log
import hub/api_session_support
import hub/company_people
import hub/context.{type Context, Context, Mattermost}
import hub/first_administrator
import hub/openapi_broken
import hub/operator
import hub/operator_words
import hub/support
import mattermost
import people.{type Person}
import pog
import rights
import sessions
import wisp.{type Response}

fn sign_in(context: Context, subject: String) -> Response {
  api_session_support.through_provider(context, subject, "Ada")
}

/// The provider answers, and then the hub loses its database.
fn sign_in_losing(
  context: Context,
  subject: String,
  lose: fn() -> Nil,
) -> Response {
  let word =
    people.Confirmed(subject:, name: "Ada", refresh_token: option.Some("r"))
  company_people.provider(
    300,
    fn(_) {
      lose()
      Ok(word)
    },
    fn(_) { Ok(word) },
  )
  |> api_session_support.through(context, _)
}

fn has_session(response: Response) -> Bool {
  api_session_support.session_of(response) |> option.is_some
}

fn enters(response: Response) -> Bool {
  response.status == 303 && has_session(response)
}

fn found(database: pog.Connection, subject: String) -> people.Listed {
  let assert Ok(everybody) = people.everybody(people.postgres(database))
  let assert Ok(listed) =
    list.find(everybody, fn(listed) { listed.person.subject == subject })
  listed
}

fn administers(database: pog.Connection, person: String) -> Bool {
  rights.check(
    rights.postgres(database),
    person:,
    action: rights.Publish,
    scope: "company",
  )
  |> result.is_ok
}

fn roles_of(
  database: pog.Connection,
  person: String,
) -> List(#(String, String, String)) {
  let assert Ok(roles) = rights.current_roles(database)
  list.filter(roles, fn(role) { role.1 == person })
}

pub fn a_person_without_an_approval_is_told_to_wait_test() -> Nil {
  use database <- support.with_database
  let context =
    Context(..support.hub(database, None), door: people.ApprovedOnly(None))
  let subject = api_session_support.fresh_subject()
  api_session_support.sign_in_failed(sign_in(context, subject), "waiting")
  let id = found(database, subject).person.id
  let assert Ok(text) = operator.run(database, operator.ListPeople)
  assert string.contains(text, id <> "  waiting  \"Ada\"")
  let assert Error(reason) =
    operator.run(database, operator.NameAdministrator(id))
  assert string.contains(operator_words.failure_to_string(reason), "waiting")
  let assert Ok(_) = operator.run(database, operator.Enable(id))
  assert enters(sign_in(context, subject))
  assert roles_of(database, id) == []
}

pub fn the_named_person_becomes_the_first_administrator_test() -> Nil {
  use database <- support.with_database
  let store = rights.postgres(database)
  let local = people.local_user.id
  let assert Ok(_) = rights.first_administrator(store, person: local)
  let subject = api_session_support.fresh_subject()
  let door =
    people.ApprovedOnly(
      first_administrator: Some(people.AdministratorSubject(subject)),
    )
  let context = Context(..support.hub(database, None), door:)
  assert enters(sign_in(context, subject))
  let id = found(database, subject).person.id
  assert administers(database, id)
  assert roles_of(database, local) == []
  let before = log.mark(database)
  assert enters(sign_in(context, subject))
  assert administers(database, id)
  assert log.named(log.after(database, before), "role.changed") == []
  let assert Ok(Nil) = rights.remove_person(store, member: id, by: "test")
  Nil
}

/// The setting also counts where everybody may enter, and names nobody else.
pub fn nobody_but_the_named_person_gets_a_role_test() -> Nil {
  use database <- support.with_database
  let subject = api_session_support.fresh_subject()
  let door =
    people.Everybody(
      first_administrator: Some(people.AdministratorSubject(subject)),
    )
  let context = Context(..support.hub(database, None), door:)
  let other = api_session_support.fresh_subject()
  assert enters(sign_in(context, other))
  assert roles_of(database, found(database, other).person.id) == []
  assert enters(sign_in(context, subject))
  let id = found(database, subject).person.id
  assert administers(database, id)
  let assert Ok(Nil) =
    rights.remove_person(rights.postgres(database), member: id, by: "test")
  Nil
}

pub fn an_administrator_who_is_there_stays_the_only_one_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let local = people.local_user.id
  let team = company_people.team_of(database, admin, local)
  let kept = roles_of(database, local)
  assert list.contains(kept, #("team/" <> team, local, "member"))
  let subject = api_session_support.fresh_subject()
  let door =
    people.Everybody(
      first_administrator: Some(people.AdministratorSubject(subject)),
    )
  assert enters(sign_in(Context(..support.hub(database, None), door:), subject))
  assert roles_of(database, found(database, subject).person.id) == []
  assert administers(database, admin)
  assert roles_of(database, local) == kept
}

/// Otherwise they would work without the role until somebody asks why.
pub fn an_appointment_without_an_answer_ends_the_session_test() -> Nil {
  use database <- support.with_database
  let subject = api_session_support.fresh_subject()
  let door =
    people.Everybody(
      first_administrator: Some(people.AdministratorSubject(subject)),
    )
  use broken, lose <- openapi_broken.database_away_later(
    Context(..support.hub(database, None), door:),
  )
  // The sign-in itself is stored.
  let context = Context(..broken, people: people.postgres(database))
  let start = log.mark(database)
  api_session_support.sign_in_failed(
    sign_in_losing(context, subject, lose),
    "no_answer",
  )
  let id = found(database, subject).person.id
  assert !administers(database, id)
  assert list.contains(
    log.who(log.targeting(log.after(database, start), "person/" <> id)),
    #("sign_out", audit.Person(id), None, audit.Done),
  )
}

/// The answer and the log are those of a defect: signing in again would not help.
pub fn a_defect_of_an_appointment_is_no_lost_answer_test() -> Nil {
  use database <- support.with_database
  let subject = api_session_support.fresh_subject()
  let door =
    people.Everybody(
      first_administrator: Some(people.AdministratorSubject(subject)),
    )
  use broken, lose <- openapi_broken.database_defect_later(
    Context(..support.hub(database, None), door:),
  )
  let context = Context(..broken, people: people.postgres(database))
  let refused = sign_in_losing(context, subject, lose)
  assert refused.status == 500
  assert !has_session(refused)
}

/// Shuts the person out and returns while that is not committed yet: nobody else
/// sees it, and the lock of the roles is held for some time.
fn shut_out_meanwhile(person: String) -> Nil {
  let shut_out = process.new_subject()
  process.spawn(fn() {
    use other <- support.with_database
    let assert Ok(Nil) =
      pog.transaction(other, fn(transaction) {
        let assert Ok(Nil) =
          people.disable(
            people.in_transaction(transaction),
            person_id: person,
            by: audit.Installation,
          )
        let assert Ok(Nil) =
          rights.remove_person(
            rights.in_transaction(transaction),
            member: person,
            by: "test",
          )
        process.send(shut_out, Nil)
        process.sleep(500)
        Ok(Nil)
      })
    Nil
  })
  let assert Ok(Nil) = process.receive(shut_out, within: 5000)
  Nil
}

pub fn whoever_is_shut_out_meanwhile_gets_no_role_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Ada").id
  shut_out_meanwhile(person)
  let refused = first_administrator.appoint(database, person)
  let roles = roles_of(database, person)
  // Another test names the first administrator.
  let assert Ok(Nil) =
    rights.remove_person(rights.postgres(database), member: person, by: "test")
  assert refused == Error(first_administrator.NotActive)
  assert roles == []
}

pub fn whoever_is_shut_out_meanwhile_joins_no_team_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let person = company_people.someone(database, "Ada").id
  let team = support.fresh("team")
  shut_out_meanwhile(person)
  let joined = operator.run(database, operator.AddToTeam(admin, team, person))
  assert roles_of(database, person) == []
  assert joined == Error(operator.PersonNotActive)
  assert string.contains(
    operator_words.failure_to_string(operator.PersonNotActive),
    "waiting, disabled",
  )
  // The team that was made for them is gone with the rest.
  assert rights.scope_exists(rights.postgres(database), scope: "team/" <> team)
    == Ok(False)
}

/// A question of this person in a conversation of their own.
fn ask(context: Context, person: Person, name: String, text: String) -> String {
  let found = process.new_subject()
  let _ = {
    use id <- access.open_conversation(context, person, name)
    let assert Ok(_) =
      context.accept_message(id, support.fresh("r"), text, "local")
    process.send(found, id)
    wisp.ok()
  }
  let assert Ok(id) = process.receive(found, within: 0)
  id
}

pub fn no_engine_works_for_a_person_who_waits_test() -> Nil {
  use database <- support.with_database
  // `is_active` is the one of `people`.
  let context = support.hub(database, None)
  support.drain(context)
  let person = company_people.waiting(database, "Ada")
  let id = ask(context, person, support.fresh("s"), "Hello")
  assert support.claim(context, support.fresh("claim")) == #(204, "")
  assert support.states(context, id) == [sessions.Failed("person_not_active")]
}

pub fn no_model_answers_for_a_person_who_waits_test() -> Nil {
  use database <- support.with_database
  let sends = process.new_subject()
  let provider = support.provider(sends, support.model, fn() { Nil })
  let context = support.hub(database, Some(provider))
  support.drain(context)
  let person = company_people.waiting(database, "Ada")
  let text = support.fresh("question")
  let id = ask(context, person, support.fresh("s"), text)
  // A turn that an engine has all the same.
  let #(claim_key, body) =
    support.claim_until(
      Context(..context, is_active: fn(_) { Ok(True) }),
      text,
      1000,
    )
  let turn =
    support.Turn(
      id: support.text_of(body, "turn_id"),
      token: support.text_of(body, "token"),
      claim_key:,
    )
  let body = support.model_body(support.model)
  assert support.call(context, turn, turn.token, "model-calls", "m-1", body)
    == #(409, "{\"error\":\"turn_stopped\"}")
  assert support.count(sends) == 0
  assert support.states(context, id) == [sessions.Stopping]
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "stopped", [])
  Nil
}

/// Work without a browser asks for a grant only after the door and the
/// appointment: without a session there is nothing to ask for.
pub fn the_grant_is_asked_for_only_after_the_appointment_test() -> Nil {
  use database <- support.with_database
  let api = fn(context: Context) {
    let store = mattermost.postgres(database, mattermost.on_mattermost)
    let http = mattermost.http("https://chat.example", "token")
    Context(..context, chats: [Mattermost(store, http)])
  }
  let subject = api_session_support.fresh_subject()
  let door =
    people.Everybody(
      first_administrator: Some(people.AdministratorSubject(subject)),
    )
  use broken, lose <- openapi_broken.database_away_later(
    Context(..support.hub(database, None), door:),
  )
  let refused =
    Context(..broken, people: people.postgres(database))
    |> api
    |> sign_in_losing(subject, lose)
  api_session_support.sign_in_failed(refused, "no_answer")
  let entered =
    sign_in(api(Context(..support.hub(database, None), door:)), subject)
  assert enters(entered)
  let assert Ok(address) = response.get_header(entered, "location")
  assert string.starts_with(address, company_people.silent_page)
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(database),
      member: found(database, subject).person.id,
      by: "test",
    )
  Nil
}
