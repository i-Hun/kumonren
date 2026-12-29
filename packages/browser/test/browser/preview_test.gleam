import browser
import gleam/json
import gleam/option.{None, Some}
import gleam/string

fn there(url: String, origin: String, label: String) -> String {
  json.to_string(
    json.object([
      #("url", json.string(url)),
      #("origin", json.string(origin)),
      #("label", json.string(label)),
      #("title", json.string("t")),
    ]),
  )
}

/// Every script sees a page of this origin.
fn ports(origin: String) -> browser.Ports {
  let page = there(origin <> "/pay?k=pw-1", origin, "Buy pw-1")
  browser.ports(box: fn(_, _) { Ok(page) }, login: fn(_) {
    Ok(Some(#("ann", "pw-1")))
  })
}

fn input(tool: String, arguments: String) -> browser.Input {
  browser.input(tool:, arguments:, conversation: "c1")
}

pub fn the_person_sees_the_action_without_the_password_test() -> Nil {
  let box = ports("https://site.test")
  let assert Ok(card) =
    browser.preview(box, input("browser_click", "{\"ref\":1}"))
  assert string.contains(card, "Click")
  assert string.contains(card, "Buy [hidden]")
  assert string.contains(card, "https://site.test/pay")
  assert !string.contains(card, "pw-1")
  let assert Ok(card) =
    browser.preview(
      box,
      input("browser_type", "{\"ref\":1,\"text\":\"hi\",\"submit\":true}"),
    )
  assert string.contains(card, "\"text\":\"hi\"")
  assert string.contains(card, "\"submits\":true")
  let assert Ok(card) = browser.preview(box, input("browser_sign_in", "{}"))
  assert string.contains(card, "Sign in to https://site.test as ann")
  assert !string.contains(card, "pw-1")
}

pub fn a_yes_holds_for_its_call_and_origin_only_test() -> Nil {
  let click = input("browser_click", "{\"ref\":1}")
  let assert Ok(card) = browser.preview(ports("https://site.test"), click)
  assert browser.approved(input("browser_click", "{\"ref\":2}"), card)
    == Error(browser.other_call)
  let assert Ok(bound) = browser.approved(click, card)
  let assert browser.Done(_) =
    browser.run_tool(ports("https://site.test"), bound)
  let assert browser.Refused(why) =
    browser.run_tool(ports("https://other.test"), bound)
  assert string.contains(why, "browser_read")
  let assert browser.Done(_) =
    browser.run_tool(ports("https://other.test"), click)
  Nil
}

pub fn there_is_nothing_to_ask_about_without_a_page_test() -> Nil {
  let assert Error(browser.Refused(_)) =
    browser.preview(ports("null"), input("browser_click", "{\"ref\":1}"))
  let none =
    browser.ports(
      box: fn(_, _) { Error(browser.outcome_unknown) },
      login: fn(_) { Ok(None) },
    )
  let assert Error(browser.Unknown) =
    browser.preview(none, input("browser_click", "{\"ref\":1}"))
  Nil
}
