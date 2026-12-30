import directory/domain.{NewUser, User}
import gleam/option.{Some}

pub fn a_missing_display_name_defaults_to_the_user_name_test() -> Nil {
  let new = NewUser("bob", Some("x-bob"), "", True)
  assert domain.checked_user(new) == Ok(NewUser(..new, name: "bob"))
}

pub fn a_user_name_is_needed_test() -> Nil {
  let new = NewUser("  ", Some("x"), "", True)
  assert domain.checked_user(new) == Error(domain.Invalid("userName"))
}

pub fn a_new_subject_supersedes_the_known_subject_test() -> Nil {
  let old =
    User("u1", "ann", Some("x-ann"), Some("previous"), "Ann", False, True)
  let new = NewUser("ann", Some("x-ann"), "Ann", True)
  let saved = domain.user_to_save("u1", new, Some("new"), Some(old))
  assert saved.subject == Some("new")
}
