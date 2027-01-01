//// The directory knows people by their address. One that the provider has not
//// verified lets its owner sign in and says nothing about who they are there.

import directory_settings
import gleam/http.{Post}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support
import hub/company.{Company, Scim}
import hub/context.{Context}
import hub/directory_word
import hub/first_administrator_oidc as oidc
import hub/router
import hub/sign_in_settings_support as fixture
import hub/support
import people
import rights
import wisp/simulate

const key = "directory-0123456789abcdef0123456789abcdef"

pub fn only_a_verified_address_finds_the_person_of_the_directory_test() -> Nil {
  use database <- support.with_database
  use #(context, settings) <- oidc.company_sign_in(database, [])
  let team = "team/" <> support.fresh("t")
  let staff = support.fresh("staff")
  let door = people.Everybody(first_administrator: None)
  let scim =
    Some(
      Scim(
        keys: [directory_settings.digest(key)],
        issuer: settings.issuer,
        claim: "email",
        groups: [#(staff, rights.Grant(team, rights.Member))],
        allowed: [],
      ),
    )
  let company =
    directory_word.provider(database, Some(Company(settings:, door:, scim:)))
  let context = Context(..context, company:, door:, scim:)
  let add = fn(path, body) {
    let answer =
      simulate.request(Post, "/scim/v2/" <> path)
      |> simulate.string_body(body)
      |> simulate.header("authorization", "Bearer " <> key)
      |> router.handle(context)
    assert answer.status == 201
    support.text_of(simulate.read_body(answer), "id")
  }
  let address = support.fresh("chief") <> "@acme.example"
  let chief =
    add("Users", "{\"userName\":\"" <> address <> "\",\"active\":true}")
  let _ =
    add(
      "Groups",
      string.concat([
        "{\"displayName\":\"",
        staff,
        "\",\"members\":[{\"value\":\"",
        chief,
        "\"}]}",
      ]),
    )
  let works_in_the_team = fn(claims) {
    let subject = support.fresh("s")
    let signed = oidc.sign_in(context, subject, claims, "HS256")
    assert api_session_support.session_of(signed) != None
    let assert Some(person) =
      fixture.person_id(database, settings.issuer, subject)
    fn() {
      rights.check(
        rights.postgres(database),
        person:,
        action: rights.Use,
        scope: team,
      )
      == Ok(Nil)
    }
  }
  let verified = works_in_the_team(oidc.signed(address))
  assert verified()

  let unverified = #("email_verified", json.bool(False))
  let other = works_in_the_team([#("email", json.string(address)), unverified])
  assert !other()
  let silent = works_in_the_team([#("email", json.string(address))])
  assert !silent()
  assert verified()
}
