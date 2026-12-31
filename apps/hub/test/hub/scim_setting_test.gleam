import directory_settings
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{Company, Invalid, Missing, Scim}
import hub/scim_setting
import people
import rights

const token = "directory-0123456789abcdef0123456789abcdef"

const issuer = "https://login.example"

fn company() -> Option(company.Company) {
  let settings =
    people.Settings(
      issuer:,
      client_id: "kumonren",
      client_secret: "client-secret",
      redirect_uri: "https://kumonren.example/auth/callback",
      scopes: [],
      params: [],
      required_claim: None,
      grant_secret: "0123456789abcdef0123456789abcdef",
    )
  Some(Company(
    settings:,
    door: people.Everybody(first_administrator: None),
    scim: None,
  ))
}

fn read(
  values: List(#(String, String)),
) -> Result(Option(company.Scim), company.Problem) {
  scim_setting.read(
    fn(name) { list.key_find(values, name) |> option.from_result },
    company(),
    ["another secret of 32 characters!"],
  )
  |> result.map(fn(read) { company.scim(read.0) })
}

pub fn the_directory_is_off_without_a_key_of_its_own_test() -> Nil {
  assert read([]) == Ok(None)
  assert read([#("KUMONREN_SCIM_TOKEN", "")]) == Ok(None)
  assert read([#("KUMONREN_SCIM_CLAIM", "oid")])
    == Error(Missing("KUMONREN_SCIM_TOKEN"))
  assert read([#("KUMONREN_SCIM_TOKEN_OTHER", token)])
    == Error(Missing("KUMONREN_SCIM_TOKEN"))
  assert read([#("KUMONREN_SCIM_TOKEN", "short")])
    == Error(Invalid("KUMONREN_SCIM_TOKEN"))
  assert read([#("KUMONREN_SCIM_TOKEN", "another secret of 32 characters!")])
    == Error(Invalid("KUMONREN_SCIM_TOKEN"))
}

pub fn a_directory_needs_a_company_provider_test() -> Nil {
  let get = fn(name) {
    case name {
      "KUMONREN_SCIM_TOKEN" -> Some(token)
      _ -> None
    }
  }
  assert scim_setting.read(get, None, [])
    == Error(Missing("KUMONREN_OIDC_ISSUER"))
  // The key of the directory is one of the secrets that no other may repeat.
  let assert Ok(#(Some(found), [first, ..])) =
    scim_setting.read(get, company(), [])
  assert first == token && option.is_some(found.scim)
}

pub fn a_second_key_is_a_secret_of_its_own_test() -> Nil {
  let name = "KUMONREN_SCIM_TOKEN_OTHER"
  let with = fn(other) {
    read([#("KUMONREN_SCIM_TOKEN", token), #(name, other)])
  }
  let other = "directory-of-tomorrow-0123456789abcdef"
  let assert Ok(Some(found)) = with(other)
  let digest = directory_settings.digest
  assert found.keys == [digest(token), digest(other)]
  let assert Ok(Some(found)) = with("")
  assert found.keys == [digest(token)]
  assert with("short") == Error(Invalid(name))
  assert with(token) == Error(Invalid(name))
  assert with("another secret of 32 characters!") == Error(Invalid(name))
}

pub fn groups_give_roles_test() -> Nil {
  let assert Ok(Some(found)) =
    read([
      #("KUMONREN_SCIM_TOKEN", token),
      #(
        "KUMONREN_SCIM_GROUPS",
        " Platform Engineers = team/platform:member; a=b=company:lead; Audit=company:auditor; Ops=company:operator",
      ),
    ])
  assert found
    == Scim(
      keys: [directory_settings.digest(token)],
      issuer:,
      claim: "sub",
      groups: [
        #("platform engineers", rights.Grant("team/platform", rights.Member)),
        #("a=b", rights.Grant("company", rights.Lead)),
        #("audit", rights.Grant("company", rights.Auditor)),
        #("ops", rights.Grant("company", rights.Operator)),
      ],
      allowed: [],
    )
}

pub fn with_a_list_a_new_person_waits_whatever_the_admission_says_test() -> Nil {
  let values = [
    #("KUMONREN_SCIM_TOKEN", token),
    #("KUMONREN_SCIM_ALLOWED_GROUPS", "staff"),
  ]
  let assert Ok(scim) = read(values)
  let named = Some(people.AdministratorSubject("ada"))
  assert scim_setting.door(people.Everybody(named), scim)
    == people.ApprovedOnly(named)
  let assert Ok(open) = read([#("KUMONREN_SCIM_TOKEN", token)])
  list.each([open, None], fn(scim) {
    assert scim_setting.door(people.Everybody(named), scim)
      == people.Everybody(named)
  })
}

pub fn a_list_of_groups_that_names_none_is_refused_test() -> Nil {
  let name = "KUMONREN_SCIM_ALLOWED_GROUPS"
  let with = fn(list) { read([#("KUMONREN_SCIM_TOKEN", token), #(name, list)]) }
  let assert Ok(Some(found)) = with(" Staff ; a=b;")
  assert found.allowed == ["staff", "a=b"]
  assert with(" ; ") == Error(Invalid(name))
  assert read([#(name, "Staff")]) == Error(Missing("KUMONREN_SCIM_TOKEN"))
}

pub fn a_mapping_that_gives_nothing_is_refused_test() -> Nil {
  use mapping <- list.each([
    "Engineers", "Engineers=team/platform", "Engineers=team/platform:owner",
    "Everyone=company:member", "A=team/a:auditor", "A=team/a:operator",
    "A=personal/x:lead", "=team/a:lead", "A=team/Not A Team:lead",
  ])
  assert read([
      #("KUMONREN_SCIM_TOKEN", token),
      #("KUMONREN_SCIM_GROUPS", mapping),
    ])
    == Error(Invalid("KUMONREN_SCIM_GROUPS"))
}
