import gleam/option.{None, Some}
import people
import people/domain
import people/ports
import people/refusal
import people/test_database

const company = domain.Person("id", "https://login.example", "ada", "Ada")

pub fn only_a_current_word_for_an_admitted_person_is_a_yes_test() -> Nil {
  assert domain.is_active(company, standing: domain.Admitted, vouched: Some(0))
  assert domain.is_active(
    company,
    standing: domain.Admitted,
    vouched: Some(domain.age_limit - 1),
  )
  assert !domain.is_active(
    company,
    standing: domain.Admitted,
    vouched: Some(domain.age_limit),
  )
  assert !domain.is_active(company, standing: domain.Admitted, vouched: None)
  assert !domain.is_active(company, standing: domain.ShutOut, vouched: Some(0))
  assert !domain.is_active(company, standing: domain.Waiting, vouched: Some(0))
}

pub fn no_answer_is_not_a_no_test() -> Nil {
  use database <- test_database.with_unavailable
  let store = people.postgres(database)
  assert people.is_active(store, person_id: "any")
    == Error(people.TryAgain("database"))
  assert refusal.store(ports.StoreDefect("broken")) == refusal.Failed("broken")
}

pub fn the_local_user_needs_no_provider_test() -> Nil {
  let local = domain.Person("local", "local", "local", "Local user")
  assert domain.is_active(local, standing: domain.Admitted, vouched: None)
}
