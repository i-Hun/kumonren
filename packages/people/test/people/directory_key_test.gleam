import gleam/dict
import gleam/option.{None, Some}
import people/provider

pub fn the_directory_knows_a_person_by_their_subject_or_by_one_claim_test() -> Nil {
  let claims = dict.from_list([#("oid", "object-1")])
  assert provider.directory_key(claims, "sub", "subject-1") == Some("subject-1")
  assert provider.directory_key(claims, "oid", "subject-1") == Some("object-1")
  assert provider.directory_key(claims, "email", "subject-1") == None
}
