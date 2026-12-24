import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Company, Company, Invalid, Missing}
import people

const settings = [
  #("KUMOREN_OIDC_ISSUER", "https://login.example/realms/acme"),
  #("KUMOREN_OIDC_CLIENT_ID", "kumoren"),
  #("KUMOREN_OIDC_CLIENT_SECRET", "client-secret"),
  #("KUMOREN_PUBLIC_URL", "https://kumoren.acme.example"),
]

fn read(
  values: List(#(String, String)),
) -> Result(Option(Company), company.Problem) {
  company.read(fn(name) { list.key_find(values, name) })
}

pub fn nothing_set_means_one_local_user_test() -> Nil {
  assert read([]) == Ok(None)
  // Compose passes a setting that nobody made as an empty text.
  let empty = list.map(settings, fn(setting) { #(setting.0, "") })
  let optional = [
    #("KUMOREN_OIDC_SCOPES", ""),
    #("KUMOREN_ADMISSION", ""),
    #("KUMOREN_FIRST_ADMINISTRATOR", ""),
  ]
  assert read(list.append(optional, empty)) == Ok(None)
}

pub fn a_company_has_its_provider_test() -> Nil {
  let assert Ok(Some(Company(settings: found, door: _))) =
    read([#("KUMOREN_OIDC_SCOPES", "offline_access email"), ..settings])
  assert found
    == people.Settings(
      issuer: "https://login.example/realms/acme",
      client_id: "kumoren",
      client_secret: "client-secret",
      redirect_uri: "https://kumoren.acme.example/auth/callback",
      scopes: ["offline_access", "email"],
    )
}

pub fn a_part_of_the_settings_is_not_the_local_user_test() -> Nil {
  use #(name, _) <- list.each(settings)
  let assert Ok(#(_, rest)) = list.key_pop(settings, name)
  assert read(rest) == Error(Missing(name))
}

fn door(values: List(#(String, String))) -> people.Door {
  let assert Ok(Some(Company(door:, ..))) = read(list.append(values, settings))
  door
}

pub fn the_installation_decides_who_enters_test() -> Nil {
  let everybody = people.Everybody(first_administrator: None)
  assert door([]) == everybody
  assert door([
      #("KUMOREN_ADMISSION", ""),
      #("KUMOREN_FIRST_ADMINISTRATOR", ""),
    ])
    == everybody
  assert door([#("KUMOREN_ADMISSION", "everybody")]) == everybody
  assert door([#("KUMOREN_ADMISSION", "approval")])
    == people.ApprovedOnly(first_administrator: None)
  let named = #("KUMOREN_FIRST_ADMINISTRATOR", "subject-1")
  assert door([named])
    == people.Everybody(first_administrator: Some("subject-1"))
  assert door([named, #("KUMOREN_ADMISSION", "approval")])
    == people.ApprovedOnly(first_administrator: Some("subject-1"))
}

pub fn an_unclear_admission_is_refused_test() -> Nil {
  use value <- list.each(["Approval", "approved", "none", " "])
  assert read([#("KUMOREN_ADMISSION", value), ..settings])
    == Error(Invalid("KUMOREN_ADMISSION"))
}

/// The end of a line from a file: no subject would ever be equal to it.
pub fn a_first_administrator_with_space_around_it_is_refused_test() -> Nil {
  use value <- list.each(["subject-1\n", "subject-1 ", "\tsubject-1", " "])
  assert read([#("KUMOREN_FIRST_ADMINISTRATOR", value), ..settings])
    == Error(Invalid("KUMOREN_FIRST_ADMINISTRATOR"))
}

pub fn an_admission_without_a_provider_is_refused_test() -> Nil {
  use setting <- list.each([
    #("KUMOREN_ADMISSION", "approval"),
    #("KUMOREN_ADMISSION", "everybody"),
    #("KUMOREN_FIRST_ADMINISTRATOR", "subject-1"),
  ])
  assert read([setting]) == Error(Missing("KUMOREN_OIDC_ISSUER"))
}

pub fn an_open_or_unclear_address_is_refused_test() -> Nil {
  use name <- list.each(["KUMOREN_OIDC_ISSUER", "KUMOREN_PUBLIC_URL"])
  use address <- list.each([
    "http://login.example",
    "login.example",
    "https://",
    "https://login.example?tenant=1",
    "https://login.example#part",
    "https://person@login.example",
  ])
  assert result.is_error(read(list.key_set(settings, name, address)))
}

pub fn the_hub_has_a_host_of_its_own_test() -> Nil {
  use address <- list.each([
    "https://acme.example/",
    "https://acme.example/kumoren",
  ])
  assert read(list.key_set(settings, "KUMOREN_PUBLIC_URL", address))
    == Error(Invalid("KUMOREN_PUBLIC_URL"))
}
