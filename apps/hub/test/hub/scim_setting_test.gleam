import gleam/list
import gleam/option.{type Option, None, Some}
import hub/company.{Company, Invalid, Missing}
import hub/scim_setting.{Scim}
import people
import rights

const token = "directory-0123456789abcdef0123456789abcdef"

const issuer = "https://login.example"

fn company() -> Option(company.Company) {
  let settings =
    people.Settings(
      issuer:,
      client_id: "kumoren",
      client_secret: "client-secret",
      redirect_uri: "https://kumoren.example/auth/callback",
      scopes: [],
      params: [],
      required_claim: None,
      grant_secret: "0123456789abcdef0123456789abcdef",
    )
  Some(Company(settings:, door: people.Everybody(first_administrator: None)))
}

fn read(
  values: List(#(String, String)),
) -> Result(Option(scim_setting.Scim), company.Problem) {
  scim_setting.read(
    fn(name) { list.key_find(values, name) |> option.from_result },
    company(),
    ["another secret of 32 characters!"],
  )
}

pub fn the_directory_is_off_without_a_key_of_its_own_test() -> Nil {
  assert read([]) == Ok(None)
  assert read([#("KUMOREN_SCIM_TOKEN", "")]) == Ok(None)
  assert read([#("KUMOREN_SCIM_CLAIM", "oid")])
    == Error(Missing("KUMOREN_SCIM_TOKEN"))
  assert read([#("KUMOREN_SCIM_TOKEN", "short")])
    == Error(Invalid("KUMOREN_SCIM_TOKEN"))
  assert read([#("KUMOREN_SCIM_TOKEN", "another secret of 32 characters!")])
    == Error(Invalid("KUMOREN_SCIM_TOKEN"))
}

pub fn a_directory_needs_a_company_provider_test() -> Nil {
  let get = fn(name) {
    case name {
      "KUMOREN_SCIM_TOKEN" -> Some(token)
      _ -> None
    }
  }
  assert scim_setting.read(get, None, [])
    == Error(Missing("KUMOREN_OIDC_ISSUER"))
}

pub fn groups_give_roles_test() -> Nil {
  let assert Ok(Some(found)) =
    read([
      #("KUMOREN_SCIM_TOKEN", token),
      #(
        "KUMOREN_SCIM_GROUPS",
        " Platform Engineers = team/platform:member; a=b=company:lead;",
      ),
    ])
  assert found
    == Scim(token:, issuer:, claim: "sub", groups: [
      #("platform engineers", rights.Grant("team/platform", rights.Member)),
      #("a=b", rights.Grant("company", rights.Lead)),
    ])
}

pub fn a_mapping_that_gives_nothing_is_refused_test() -> Nil {
  use mapping <- list.each([
    "Engineers", "Engineers=team/platform", "Engineers=team/platform:owner",
    "Everyone=company:member", "A=personal/x:lead", "=team/a:lead",
    "A=team/Not A Team:lead",
  ])
  assert read([
      #("KUMOREN_SCIM_TOKEN", token),
      #("KUMOREN_SCIM_GROUPS", mapping),
    ])
    == Error(Invalid("KUMOREN_SCIM_GROUPS"))
}
