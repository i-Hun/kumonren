import audit
import exception
import gleam/erlang/process
import gleam/http.{Get}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{Browser}
import hub/context.{type Context, Context}
import hub/first_administrator_oidc as oidc
import hub/router
import hub/support
import people
import pog
import rights
import sign_in_providers
import wisp/simulate

const email = oidc.email

pub fn only_the_verified_email_in_the_signed_id_token_bootstraps_test() -> Nil {
  use database <- support.with_database
  use #(context, settings) <- oidc.company_sign_in(database, [
    #("KUMONREN_FIRST_ADMINISTRATOR_EMAIL", email),
  ])
  let failed = [
    #("false", email, [#("email_verified", json.bool(False))]),
    #("text", email, [#("email_verified", json.string("true"))]),
    #("number", email, [#("email_verified", json.int(1))]),
    #("missing", email, []),
    #("different", "another@example.com", [#("email_verified", json.bool(True))]),
  ]
  test_profiles(context, settings, failed)
  let subject = support.fresh("email-admin")
  api_session_support.sign_in_failed(
    oidc.sign_in(context, subject, [], "HS256"),
    "waiting",
  )
  let assert Ok(_) =
    rights.first_administrator(
      rights.postgres(database),
      person: people.local_user.id,
    )
  use <- exception.defer(fn() {
    remove_administrator(database, people.local_user.id)
  })
  let signed_in = oidc.sign_in(context, subject, oidc.signed(email), "HS256")
  assert api_session_support.session_of(signed_in) != None
  let admin = listed(database, subject).person.id
  use <- exception.defer(fn() { remove_administrator(database, admin) })
  assert company_administrators(database) == [admin]
  assert api_session_support.session_of(oidc.sign_in(
      context,
      subject,
      oidc.signed(email),
      "HS256",
    ))
    != None
  let other = support.fresh("other-email-admin")
  api_session_support.sign_in_failed(
    oidc.sign_in(context, other, oidc.signed(email), "HS256"),
    "waiting",
  )
  assert listed(database, other).status == people.Waiting
  assert company_administrators(database) == [admin]
}

fn test_profiles(
  context: Context,
  settings: people.Settings,
  profiles: List(#(String, String, List(#(String, Json)))),
) -> Nil {
  list.each(profiles, fn(profile) {
    let #(name, address, claims) = profile
    let subject = support.fresh(name)
    let returned =
      oidc.sign_in(
        context,
        subject,
        [#("email", json.string(address)), ..claims],
        "HS256",
      )
    api_session_support.sign_in_failed(returned, "waiting")
    assert listed(context.database, subject).status == people.Waiting
  })
  let unsigned =
    oidc.sign_in(context, support.fresh("unsigned"), oidc.signed(email), "none")
  api_session_support.sign_in_failed(unsigned, "refused")
  let forged =
    oidc.sign_in(context, support.fresh("forged"), oidc.signed(email), "forged")
  api_session_support.sign_in_failed(forged, "refused")
  let restricted =
    people.Settings(..settings, required_claim: Some(#("department", "acme")))
  let context = Context(..context, company: Some(people.provider(restricted)))
  let denied =
    oidc.sign_in(
      context,
      support.fresh("missing-claim"),
      oidc.signed(email),
      "HS256",
    )
  api_session_support.sign_in_failed(denied, "refused")
  assert company_administrators(context.database) == []
}

pub fn two_verified_subjects_cannot_both_bypass_approval_test() -> Nil {
  use database <- support.with_database
  use #(context, _) <- oidc.company_sign_in(database, [
    #("KUMONREN_FIRST_ADMINISTRATOR_EMAIL", email),
  ])
  let subjects = [support.fresh("racer"), support.fresh("racer")]
  let ready = process.new_subject()
  let done = process.new_subject()
  list.each(subjects, fn(subject) {
    process.spawn(fn() {
      use database <- support.with_database
      let context =
        Context(..context, database:, people: people.postgres(database))
      let returned =
        oidc.callback(context, subject, oidc.signed(email), "HS256")
      let go = process.new_subject()
      process.send(ready, go)
      let assert Ok(Nil) = process.receive(go, 5000)
      process.send(done, #(subject, router.handle(returned, context)))
    })
  })
  let assert Ok(first) = process.receive(ready, 5000)
  let assert Ok(second) = process.receive(ready, 5000)
  process.send(first, Nil)
  process.send(second, Nil)
  let assert Ok(one) = process.receive(done, 5000)
  let assert Ok(two) = process.receive(done, 5000)
  let assert #(winners, [#(waiting, refused)]) =
    list.partition([one, two], fn(entry) {
      api_session_support.session_of(entry.1) != None
    })
  let assert [#(winner, _)] = winners
  api_session_support.sign_in_failed(refused, "waiting")
  assert listed(database, waiting).status == people.Waiting
  let admin = listed(database, winner).person.id
  use <- exception.defer(fn() { remove_administrator(database, admin) })
  assert company_administrators(database) == [admin]
}

pub fn the_named_subject_still_bootstraps_from_a_real_sign_in_test() -> Nil {
  use database <- support.with_database
  let subject = support.fresh("subject-admin")
  use #(context, _) <- oidc.company_sign_in(database, [
    #("KUMONREN_FIRST_ADMINISTRATOR", subject),
  ])
  let signed_in = oidc.sign_in(context, subject, [], "HS256")
  assert api_session_support.session_of(signed_in) != None
  let admin = listed(database, subject).person.id
  use <- exception.defer(fn() { remove_administrator(database, admin) })
  assert company_administrators(database) == [admin]
}

pub fn a_disabled_person_with_the_verified_email_stays_out_test() -> Nil {
  use database <- support.with_database
  use #(context, _) <- oidc.company_sign_in(database, [
    #("KUMONREN_FIRST_ADMINISTRATOR_EMAIL", email),
  ])
  let subject = support.fresh("disabled-admin")
  api_session_support.sign_in_failed(
    oidc.sign_in(context, subject, [], "HS256"),
    "waiting",
  )
  let assert Ok(Nil) =
    people.disable(
      context.people,
      person_id: listed(database, subject).person.id,
      by: audit.Installation,
    )
  let refused = oidc.sign_in(context, subject, oidc.signed(email), "HS256")
  api_session_support.sign_in_failed(refused, "disabled")
  assert listed(database, subject).status == people.Disabled
  assert company_administrators(database) == []
}

pub fn the_provider_cannot_redirect_the_token_exchange_test() -> Nil {
  use database <- support.with_database
  use #(context, _) <- oidc.company_sign_in(database, [])
  let subject = support.fresh("token-redirect")
  let redirected =
    oidc.sign_in(context, subject, oidc.signed(email), "redirect")
  api_session_support.sign_in_failed(redirected, "no_answer")
}

fn company_administrators(database: pog.Connection) -> List(String) {
  let assert Ok(roles) = rights.current_roles(database)
  list.filter_map(roles, fn(role) {
    case role {
      #("company", person, "lead") -> Ok(person)
      _ -> Error(Nil)
    }
  })
}

fn remove_administrator(database: pog.Connection, member: String) -> Nil {
  let assert Ok(Nil) =
    rights.remove_person(rights.postgres(database), member:, by: "test")
  Nil
}

fn listed(database: pog.Connection, subject: String) -> people.Listed {
  let assert Ok(everybody) = people.everybody(people.postgres(database))
  let assert Ok(person) =
    list.find(everybody, fn(item) { item.person.subject == subject })
  person
}

/// The directory of the company could not take in the word of the provider. The
/// provider has given a new refresh token by then, and may accept no older one.
pub fn a_word_that_is_not_recorded_keeps_the_new_refresh_token_test() -> Nil {
  use database <- support.with_database
  use #(context, settings) <- oidc.company_sign_in(database, [])
  let recorded = process.new_subject()
  list.each([Ok(Nil), Error(people.Unrecorded), Ok(Nil)], process.send(
    recorded,
    _,
  ))
  let provider =
    people.observed_provider(settings, seen: fn(_, _) {
      let assert Ok(answer) = process.receive(recorded, 0)
      answer
    })
  let door = people.Everybody(first_administrator: None)
  let context = Context(..context, company: Some(provider), door:)
  let signed = oidc.sign_in(context, support.fresh("rotated"), [], "HS256")
  let assert Some(cookie) = api_session_support.session_of(signed)
  let assert Ok(_) =
    pog.query(
      "update people.browser_session
      set confirmed_at = clock_timestamp() - interval '16 minutes'",
    )
    |> pog.execute(database)
  let me = fn() {
    let answer =
      api_session_support.ask(Browser(cookie, ""), Get, "/api/v1/me")
      |> router.handle(context)
    #(answer.status, simulate.read_body(answer))
  }
  assert me().0 == 503
  let #(status, body) = me()
  assert status == 200 && string.contains(body, "Refresh 2") as body
}

/// A provider of the web UI has no process under the supervisor of the hub. The
/// first question starts it, and it stays for the next ones.
pub fn a_provider_that_nobody_supervises_answers_test() -> Nil {
  use database <- support.with_database
  use #(context, settings) <- oidc.company_sign_in(database, [])
  let context =
    Context(
      ..context,
      company: Some(sign_in_providers.provider(settings)),
      door: people.Everybody(first_administrator: None),
    )
  use _ <- list.each([1, 2])
  let signed = oidc.sign_in(context, support.fresh("on-demand"), [], "HS256")
  assert api_session_support.session_of(signed) != None
  let forged = oidc.sign_in(context, support.fresh("on-demand"), [], "forged")
  api_session_support.sign_in_failed(forged, "refused")
}
