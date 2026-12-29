import browser
import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import pog
import storage

fn pool() -> pog.Connection {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name("browser_test")
  let assert Ok(config) = storage.pool(name, url, 3)
  let assert Ok(started) = pog.start(config)
  started.data
}

fn someone() -> String {
  "browser-test-" <> int.to_string(int.random(1_000_000_000))
}

pub fn a_sign_in_is_saved_replaced_listed_and_deleted_test() -> Nil {
  let database = pool()
  let person = someone()
  let origin = "https://example.com"
  let assert Ok(Nil) =
    browser.save(database, person:, origin:, username: "a", sealed: <<1>>)
  let assert Ok(Nil) =
    browser.save(database, person:, origin:, username: "b", sealed: <<2>>)
  let assert Ok([login]) = browser.list(database, person)
  assert #(login.origin, login.username) == #(origin, "b")
  let assert Ok(Some(found)) = browser.find(database, person:, origin:)
  assert found.sealed == <<2>>
  assert browser.replace(database, before: found, sealed: <<3>>) == Ok(True)
  // Who holds the old value changes nothing.
  assert browser.replace(database, before: found, sealed: <<4>>) == Ok(False)
  let assert Ok(all) = browser.all(database)
  assert list.any(all, fn(one) { one.person == person && one.sealed == <<3>> })
  assert browser.delete(database, person:, origin:) == Ok(True)
  assert browser.delete(database, person:, origin:) == Ok(False)
  assert browser.find(database, person:, origin:) == Ok(None)
}

pub fn a_person_has_a_bounded_number_of_sign_ins_and_can_be_forgotten_test() -> Nil {
  let database = pool()
  let person = someone()
  let save = fn(number) {
    browser.save(
      database,
      person:,
      origin: "https://" <> int.to_string(number) <> ".test",
      username: "a",
      sealed: <<1>>,
    )
  }
  list.each(list.repeat("", 100) |> list.index_map(fn(_, i) { i }), fn(i) {
    let assert Ok(Nil) = save(i)
  })
  assert save(100) == Error(browser.TooMany)
  // Replacing one of them is still possible.
  assert save(5) == Ok(Nil)
  assert browser.forget(database, person) == Ok(Nil)
  assert browser.list(database, person) == Ok([])
}

pub fn a_restore_forgets_the_sign_ins_of_everybody_test() -> Nil {
  let database = pool()
  let origin = "https://example.com"
  let people = [someone(), someone()]
  list.each(people, fn(person) {
    let assert Ok(Nil) =
      browser.save(database, person:, origin:, username: "a", sealed: <<1>>)
  })
  let assert Ok(deleted) = browser.forget_all(database)
  assert deleted >= 2
  assert browser.all(database) == Ok([])
  assert browser.forget_all(database) == Ok(0)
}

pub fn what_a_person_stores_is_checked_test() -> Nil {
  let check = fn(address, username, password) {
    browser.check(address:, username:, password:)
  }
  assert check("https://A.example/x", "u", "p") == Ok("https://a.example")
  assert check("http://a.example", "u", "p") == Error(browser.BadAddress)
  assert check("https://a.example", "", "p") == Error(browser.BadUsername)
  assert check("https://a.example", "u", string.repeat("p", 1001))
    == Error(browser.BadPassword)
}
