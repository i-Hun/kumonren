//// Two providers side by side, on a real PostgreSQL.

import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import people
import people/ports
import people/test_database
import people_background as away
import pog
import sign_in_providers
import storage

fn stored(name: String) -> sign_in_providers.Stored {
  sign_in_providers.stored(
    name,
    "Partners",
    "https://" <> name <> ".example",
    "kumonren",
    <<1, 2>>,
    "email",
    "",
    "",
    False,
    True,
    0,
  )
}

fn unique() -> String {
  "p" <> string.lowercase(test_database.fresh())
}

/// The provider of the environment and another one, which knows people by the
/// same subjects.
fn both(
  subject: String,
  issuer: String,
  on: fn() -> Bool,
) -> #(people.Provider, people.Provider) {
  let first =
    test_database.provider(process.new_subject(), subject, fn() {
      Ok(test_database.word(subject))
    })
  let other = ports.Provider(..first, issuer:)
  let find = fn(asked) -> Result(Option(people.Provider), _) {
    case asked == issuer && on() {
      True -> Ok(Some(other))
      False -> Ok(None)
    }
  }
  #(sign_in_providers.with_others(first, find:), other)
}

fn holds(
  database: pog.Connection,
  provider: people.Provider,
  cookie: String,
) -> Bool {
  let store = people.postgres(database)
  let held = people.session_holds(store, Some(provider), cookie:)
  let resumed =
    people.resume_session(store, Some(provider), cookie:, unattended: False)
  case resumed {
    Ok(_) -> {
      assert held == Ok(True)
      True
    }
    Error(refusal) -> {
      assert refusal == people.NotSignedIn
      assert held == Ok(False)
      False
    }
  }
}

pub fn the_same_subject_at_two_providers_is_two_people_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let #(provider, other) =
    both(test_database.fresh(), "https://partner.example", fn() { True })
  let assert Ok(one) = test_database.sign_in(store, provider)
  let assert Ok(two) = test_database.sign_in(store, other)
  assert one.person.subject == two.person.subject
  assert one.person.name == two.person.name
  assert one.person.id != two.person.id
  assert two.person.issuer == "https://partner.example"

  // Both sessions live at the same hub, also when they have to be confirmed.
  list.each([one, two], fn(signed) {
    assert holds(database, provider, signed.cookie)
    test_database.age(database, signed.cookie, 1000.0, 0.0, 900.0)
    let assert Ok(visit) =
      people.resume_session(
        store,
        Some(provider),
        cookie: signed.cookie,
        unattended: False,
      )
    assert visit.person.id == signed.person.id
  })
}

pub fn each_person_is_asked_about_at_their_own_provider_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let #(provider, other) =
    both(test_database.fresh(), "https://partner.example", fn() { True })
  let assert Ok(two) = test_database.sign_in(store, other)
  let assert Ok(Nil) = test_database.give(store, other, two.person.id)
  test_database.age_word(database, two.person.id, 1000.0)
  assert away.may_start(store, Some(provider), two.person.id)
    == Ok(people.MayStart)
  // The other way round the grant of one is none of the other.
  let assert Ok(one) = test_database.sign_in(store, provider)
  assert test_database.give(store, other, one.person.id)
    == Error(people.ProviderRefused("another person"))
}

pub fn a_provider_that_is_off_vouches_for_nobody_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let #(on, _) =
    both(test_database.fresh(), "https://partner.example", fn() { True })
  let #(off, other) =
    both(test_database.fresh(), "https://partner.example", fn() { False })
  let assert Ok(signed) = test_database.sign_in(store, other)
  assert holds(database, on, signed.cookie)
  assert !holds(database, off, signed.cookie)
  let assert Ok(None) =
    sign_in_providers.of_issuer(off, "https://partner.example")
  let assert Ok(Some(_)) =
    sign_in_providers.of_issuer(off, test_database.issuer)
  Nil
}

pub fn signing_out_a_provider_leaves_the_others_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let issuer = "https://" <> unique() <> ".example"
  let #(provider, other) = both(test_database.fresh(), issuer, fn() { True })
  let assert Ok(one) = test_database.sign_in(store, provider)
  let assert Ok(two) = test_database.sign_in(store, other)
  let assert Ok(Nil) = test_database.give(store, other, two.person.id)
  let assert Ok(Nil) = sign_in_providers.sign_out(database, issuer)
  assert holds(database, provider, one.cookie)
  assert !holds(database, provider, two.cookie)
  assert people.is_active(store, one.person.id) == Ok(True)
  assert people.is_active(store, two.person.id) == Ok(False)
  assert away.grant(store, two.person.id) == Ok(people.Absent)
}

/// While the provider answers, somebody turns it off, and that transaction is
/// still open when the answer is written. It vouches for nobody.
pub fn a_late_answer_vouches_for_nobody_who_was_signed_out_test() -> Nil {
  use database <- test_database.with_db
  let store = people.postgres(database)
  let issuer = "https://" <> unique() <> ".example"
  let #(_, other) = both(test_database.fresh(), issuer, fn() { True })
  let done = process.new_subject()
  let closing =
    ports.Provider(..other, refresh: fn(_, subject) {
      let signed_out = process.new_subject()
      process.spawn(fn() {
        let closed =
          storage.transaction(database, string.inspect, fn(transaction) {
            let assert Ok(Nil) = sign_in_providers.sign_out(transaction, issuer)
            process.send(signed_out, Nil)
            process.sleep(300)
            Ok(Nil)
          })
        process.send(done, closed)
      })
      let assert Ok(Nil) = process.receive(signed_out, within: 5000)
      Ok(test_database.word(subject))
    })
  let late = fn(ask: fn(people.SignedIn) -> Nil) {
    let assert Ok(signed) = test_database.sign_in(store, other)
    let id = signed.person.id
    let assert Ok(Nil) = test_database.give(store, other, id)
    test_database.age(database, signed.cookie, 1000.0, 0.0, 1000.0)
    test_database.age_word(database, id, 1000.0)
    ask(signed)
    assert process.receive(done, within: 5000) == Ok(Ok(Nil))
    assert people.is_active(store, id) == Ok(False)
    assert away.grant(store, id) == Ok(people.Absent)
  }
  late(fn(signed) {
    assert away.may_go_on(store, Some(closing), signed.person.id) == Ok(False)
  })
  late(fn(signed) {
    let resumed =
      people.resume_session(
        store,
        Some(closing),
        cookie: signed.cookie,
        unattended: False,
      )
    assert resumed == Error(people.NotSignedIn)
  })
}

pub fn two_people_do_not_overwrite_each_other_test() -> Nil {
  use database <- test_database.with_db
  let name = unique()
  let new = stored(name)
  let assert Ok(Some(first)) = sign_in_providers.save(database, new, None)
  // The name and the issuer are taken.
  assert sign_in_providers.save(database, new, None) == Ok(None)
  let twin =
    sign_in_providers.stored(
      unique(),
      new.label,
      new.issuer,
      new.client_id,
      new.sealed_secret,
      "",
      "",
      "",
      False,
      True,
      0,
    )
  assert sign_in_providers.save(database, twin, None) == Ok(None)
  let assert Ok(Some(second)) =
    sign_in_providers.save(database, new, Some(first))
  assert second != first
  assert sign_in_providers.save(database, new, Some(first)) == Ok(None)

  let find = fn() {
    let assert Ok(all) = sign_in_providers.all(database)
    let assert Ok(found) = list.find(all, fn(one) { one.name == name })
    found
  }
  assert find().issuer == new.issuer
  assert sign_in_providers.replace_secret(database, new, <<3>>) == Ok(True)
  assert sign_in_providers.replace_secret(database, new, <<4>>) == Ok(False)
  assert find() == sign_in_providers.with_secret(find(), <<3>>)
  assert find().sealed_secret == <<3>>
  assert sign_in_providers.hold(database, new.issuer) == Ok(True)
  assert sign_in_providers.remove(database, name) == Ok(True)
  assert sign_in_providers.remove(database, name) == Ok(False)
  assert sign_in_providers.hold(database, new.issuer) == Ok(False)
}

pub fn the_issuer_of_a_provider_never_changes_test() -> Nil {
  use database <- test_database.with_db
  let new = stored(unique())
  let assert Ok(Some(revision)) = sign_in_providers.save(database, new, None)
  let moved =
    sign_in_providers.stored(
      new.name,
      new.label,
      "https://elsewhere.example",
      new.client_id,
      new.sealed_secret,
      "",
      "",
      "",
      False,
      True,
      revision,
    )
  assert sign_in_providers.save(database, moved, Some(revision)) == Ok(None)
  let assert Ok(True) = sign_in_providers.remove(database, new.name)
  Nil
}

pub fn a_name_is_plain_test() -> Nil {
  assert list.all(["a", "partners-2"], sign_in_providers.is_name)
  assert !list.any(
    ["", "-a", "A", "a b", "a:b", string.repeat("a", 41)],
    sign_in_providers.is_name,
  )
}
