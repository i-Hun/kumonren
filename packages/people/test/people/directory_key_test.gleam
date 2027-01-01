import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import people/provider

pub fn the_directory_knows_a_person_by_their_subject_or_by_one_claim_test() -> Nil {
  let claims = dict.from_list([#("oid", "object-1")])
  let key = fn(claim) {
    provider.directory_key(
      claims,
      claim,
      subject: "subject-1",
      verified_email: None,
    )
  }
  assert key("sub") == Some("subject-1")
  assert key("oid") == Some("object-1")
  assert key("email") == None
}

pub fn an_address_counts_when_the_provider_verified_it_test() -> Nil {
  let address = "ann@acme.example"
  let claims = dict.from_list([#("email", address)])
  use verified_email <- list.each([Some(address), None])
  assert provider.directory_key(
      claims,
      "email",
      subject: "subject-1",
      verified_email:,
    )
    == verified_email
}
