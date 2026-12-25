import directory/domain
import directory/fake
import directory/ports
import directory/save_user/handler
import gleam/erlang/process
import gleam/option.{type Option, None, Some}

fn new(user_name: String, external_id: String) -> domain.NewUser {
  domain.NewUser(user_name, Some(external_id), "", True)
}

fn save(
  users: List(domain.User),
  found: option.Option(ports.Found),
  change: handler.Change,
  user: domain.NewUser,
) -> #(Result(domain.User, handler.Refusal), Option(fake.Wrote)) {
  let wrote = process.new_subject()
  let store = fake.store(users, [], found, wrote)
  let answer = handler.handle(store, handler.Command(change, user, None))
  #(answer, option.from_result(process.receive(wrote, 0)))
}

pub fn a_new_person_is_written_under_what_the_directory_knows_them_by_test() -> Nil {
  let assert #(Ok(user), Some(fake.WroteUser(written, "x-bob"))) =
    save([], None, handler.Create("u2"), new("bob", "x-bob"))
  assert user == written
  assert user.id == "u2"
  // Without a name the screen shows the user name.
  assert user.name == "bob"
  assert !user.shut
}

pub fn without_an_external_id_the_user_name_names_them_test() -> Nil {
  let user = domain.NewUser("bob", Some(""), "Bob", True)
  let assert #(Ok(_), Some(fake.WroteUser(written, "bob"))) =
    save([], None, handler.Create("u2"), user)
  assert written.external_id == None
}

pub fn a_person_who_is_there_is_not_created_twice_test() -> Nil {
  let found = Some(ports.Found(fake.ann(), removed: False))
  assert save([], found, handler.Create("u2"), new("ann", "x-ann"))
    == #(Error(handler.Refused(domain.Taken("externalId"))), None)
}

pub fn a_removed_person_comes_back_as_they_were_test() -> Nil {
  let found = Some(ports.Found(fake.ann(), removed: True))
  let assert #(Ok(user), Some(_)) =
    save([], found, handler.Create("u2"), new("ann", "x-ann"))
  assert user.id == "u1"
  assert user.shut
  assert user.subject == Some("x-ann")
  assert user.active
}

pub fn a_user_name_belongs_to_one_person_test() -> Nil {
  assert save([fake.ann()], None, handler.Create("u2"), new("ann", "x-2"))
    == #(Error(handler.Refused(domain.Taken("userName"))), None)
}

pub fn only_a_person_who_is_there_is_replaced_test() -> Nil {
  assert save([], None, handler.Replace("u9"), new("ann", "x-ann"))
    == #(Error(handler.Refused(domain.NotFound)), None)
}

pub fn a_replaced_person_does_not_take_the_id_of_another_test() -> Nil {
  let found = Some(ports.Found(fake.ann(), removed: False))
  let other = domain.User(..fake.ann(), id: "u2", user_name: "bob")
  assert save([other], found, handler.Replace("u2"), new("bob", "x-ann"))
    == #(Error(handler.Refused(domain.Taken("externalId"))), None)
}

pub fn a_user_name_is_needed_test() -> Nil {
  assert save([], None, handler.Create("u2"), new("  ", "x"))
    == #(Error(handler.Refused(domain.Invalid("userName"))), None)
}
