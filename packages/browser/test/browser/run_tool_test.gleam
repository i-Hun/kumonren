import browser/ports.{type Ports, Ports}
import browser/run_tool/handler.{Done, Input, Refused, Shown, Unknown}
import gleam/bit_array
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

const secret = "s3cr\"et pw&1"

/// A box that answers the script holding `mark` with the text.
fn ports(
  answers: List(#(String, String)),
  stored: Option(#(String, String)),
) -> Ports {
  Ports(
    box: fn(script, _) {
      case
        list.find(answers, fn(answer) { string.contains(script, answer.0) })
      {
        Ok(#(_, text)) -> Ok(text)
        Error(Nil) -> Error(ports.OutcomeUnknown)
      }
    },
    login: fn(origin) {
      case origin {
        "https://site.test" -> Ok(stored)
        _ -> Ok(None)
      }
    },
  )
}

fn run(ports: Ports, tool: String, arguments: String) -> handler.Output {
  handler.handle(
    ports,
    Input(tool:, arguments:, conversation: "c1", origin: None),
  )
}

fn page(url: String, title: String) -> String {
  json.to_string(
    json.object([#("url", json.string(url)), #("title", json.string(title))]),
  )
}

pub fn open_tells_where_the_browser_is_test() -> Nil {
  let box = ports([#("# open", page("https://site.test/", "Home"))], None)
  assert run(box, "browser_open", "{\"url\":\"https://site.test/\"}")
    == Done(page("https://site.test/", "Home"))
}

pub fn an_address_that_is_not_web_is_never_sent_test() -> Nil {
  let box =
    Ports(box: fn(_, _) { Ok(page("x", "ran")) }, login: fn(_) { Ok(None) })
  let assert Refused(_) =
    run(box, "browser_open", "{\"url\":\"file:///etc/passwd\"}")
  Nil
}

pub fn bad_arguments_and_unknown_tools_are_refused_test() -> Nil {
  let box = ports([], None)
  let assert Refused(_) = run(box, "browser_open", "{}")
  let assert Refused(_) = run(box, "browser_click", "{\"ref\":\"1\"}")
  let assert Refused(_) = run(box, "browser_type", "{\"ref\":1}")
  let assert Refused(_) = run(box, "browser_eval", "{}")
  Nil
}

pub fn a_box_without_an_answer_leaves_the_outcome_unknown_test() -> Nil {
  let box = ports([], None)
  assert run(box, "browser_click", "{\"ref\":1}") == Unknown
  assert run(box, "browser_read", "{}") == Unknown
  assert run(box, "browser_screenshot", "{}") == Unknown
  assert run(box, "browser_sign_in", "{}") == Unknown
  let garbled = ports([#("", "not json")], None)
  assert run(garbled, "browser_read", "{}") == Unknown
}

pub fn an_error_of_the_browser_is_told_to_the_model_test() -> Nil {
  let box = ports([#("", "{\"error\":\"unknown ref\"}")], None)
  assert run(box, "browser_click", "{\"ref\":9}") == Refused("unknown ref")
  assert run(box, "browser_type", "{\"ref\":9,\"text\":\"a\",\"submit\":true}")
    == Refused("unknown ref")
}

pub fn read_hides_the_stored_password_wherever_the_page_echoes_it_test() -> Nil {
  let echoed =
    json.to_string(
      json.object([
        #(
          "url",
          json.string("https://site.test/?p=s3cr%22et+pw%261&q=" <> secret),
        ),
        #("title", json.string(secret)),
        #(
          "text",
          json.string(
            string.repeat("a", 11_995) <> secret <> " s3cr\\\"et pw&1",
          ),
        ),
        #(
          "elements",
          json.preprocessed_array([
            json.object([
              #("ref", json.int(1)),
              #("tag", json.string("input")),
              #("type", json.string("text")),
              #("label", json.string(secret)),
              #("value", json.string(string.repeat("b", 95) <> secret)),
            ]),
          ]),
        ),
      ]),
    )
  let box = ports([#("", echoed)], Some(#("ann", secret)))
  let assert Done(text) = run(box, "browser_read", "{}")
  assert !string.contains(text, "s3cr")
  assert string.contains(text, "[hidden]")
}

pub fn a_screenshot_is_bytes_test() -> Nil {
  let data = bit_array.base64_encode(<<255, 216, 255, 1, 2>>, True)
  let box = ports([#("# screenshot", data)], None)
  let assert Shown(_, image) = run(box, "browser_screenshot", "{}")
  assert image == <<255, 216, 255, 1, 2>>
  let failed = ports([#("", "{\"error\":\"no screenshot\"}")], None)
  assert run(failed, "browser_screenshot", "{}") == Refused("no screenshot")
}

pub fn sign_in_fills_the_login_of_the_origin_and_never_tells_it_test() -> Nil {
  let after =
    json.to_string(
      json.object([
        #("url", json.string("https://site.test/?password=" <> secret)),
        #("title", json.string("Hello " <> secret)),
        #("filled", json.array(["username", "password"], json.string)),
      ]),
    )
  let box =
    ports(
      [
        #("# sign_in", after),
        #("# where", page("https://site.test/login", "Sign in")),
      ],
      Some(#("ann", secret)),
    )
  let assert Done(text) = run(box, "browser_sign_in", "{}")
  assert !string.contains(text, "s3cr")
  assert string.contains(text, "filled")
}

pub fn sign_in_is_only_for_the_origin_of_the_login_test() -> Nil {
  let box =
    ports(
      [#("", page("https://other.test/login", "Sign in"))],
      Some(#("ann", secret)),
    )
  let assert Refused(text) = run(box, "browser_sign_in", "{}")
  assert string.contains(text, "https://other.test")
  assert string.contains(text, "Connections")
}

pub fn a_login_that_cannot_be_read_hides_the_page_test() -> Nil {
  let box =
    Ports(
      box: fn(_, _) { Ok(page("https://site.test/", secret)) },
      login: fn(_) { Error(ports.LoginUnavailable) },
    )
  let assert Refused(text) =
    run(box, "browser_open", "{\"url\":\"https://a.b\"}")
  assert !string.contains(text, "s3cr")
  let assert Refused(_) = run(box, "browser_sign_in", "{}")
  Nil
}

pub fn a_sign_in_uses_the_origin_that_was_approved_test() -> Nil {
  let there =
    json.to_string(
      json.object([
        #("url", json.string("https://other.test/")),
        #("origin", json.string("https://site.test")),
        #("title", json.string("t")),
      ]),
    )
  let filled =
    json.to_string(
      json.object([
        #("url", json.string("https://site.test/")),
        #("title", json.string("t")),
        #("filled", json.array(["password"], json.string)),
      ]),
    )
  let box =
    ports([#("# where", there), #("# sign_in", filled)], Some(#("ann", secret)))
  let assert Done(_) =
    handler.handle(
      box,
      Input(
        tool: "browser_sign_in",
        arguments: "{}",
        conversation: "c1",
        origin: Some("https://site.test"),
      ),
    )
  Nil
}

pub fn a_password_cut_off_by_the_page_script_is_still_hidden_test() -> Nil {
  let cut = string.slice(string.repeat("x", 95) <> secret, 0, 100)
  let element =
    json.object([
      #("ref", json.int(1)),
      #("tag", json.string("input")),
      #("type", json.string("text")),
      #("label", json.string(cut)),
      #("value", json.string(cut)),
    ])
  let read =
    json.to_string(
      json.object([
        #("url", json.string("https://site.test/")),
        #("title", json.string("t")),
        #("text", json.string("")),
        #("elements", json.preprocessed_array([element])),
      ]),
    )
  let box = ports([#("# read", read)], Some(#("ann", secret)))
  let assert Done(shown) = run(box, "browser_read", "{}")
  assert !string.contains(shown, "s3cr")
}
