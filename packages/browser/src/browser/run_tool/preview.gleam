//// What a person sees of a call before they allow it, and what their yes then
//// holds for: the same call, on the origin that they saw.

import browser/commands
import browser/domain
import browser/ports.{type Ports}
import browser/redaction
import browser/run_tool/handler.{type Input, type Output, Input, Refused}
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string

const step_seconds = 75

const shown_limit = 300

pub type OtherCall {
  OtherCall
}

pub fn handle(ports: Ports, input: Input) -> Result(String, Output) {
  let Input(tool:, arguments:, ..) = input
  case tool {
    "browser_open" -> {
      use url <- result.map(handler.read_arguments(
        arguments,
        handler.url_field(),
      ))
      card("Open " <> url, "", [], input)
    }
    "browser_click" -> {
      use ref <- result.try(handler.read_arguments(
        arguments,
        handler.ref_field(),
      ))
      use page <- result.map(look(ports, input, ref))
      let action = "Click \"" <> page.label <> "\" on " <> page.url
      card(action, page.origin, element(page), input)
    }
    "browser_type" -> {
      use #(ref, text, submit) <- result.try(handler.typed(arguments))
      use page <- result.map(look(ports, input, ref))
      let action = "Type into \"" <> page.label <> "\" on " <> page.url
      let fields = [
        #("text", json.string(text)),
        #("submits", json.bool(submit)),
        ..element(page)
      ]
      card(action, page.origin, fields, input)
    }
    "browser_sign_in" -> {
      use page <- result.try(look(ports, input, 0))
      use #(origin, username, _) <- result.map(handler.account(ports, page.url))
      let action = "Sign in to " <> origin <> " as " <> username
      card(action, page.origin, [], input)
    }
    "browser_read" -> {
      use page <- result.map(look(ports, input, 0))
      card("Read the page " <> page.url, page.origin, [], input)
    }
    "browser_screenshot" -> {
      use page <- result.map(look(ports, input, 0))
      card("Take a screenshot of " <> page.url, page.origin, [], input)
    }
    _ -> Error(Refused("unknown browser tool"))
  }
}

pub fn approved(input: Input, card: String) -> Result(Input, OtherCall) {
  let decoder = {
    use origin <- decode.field("origin", decode.string)
    use call <- decode.field("call", decode.string)
    decode.success(#(origin, call))
  }
  case json.parse(card, decoder) {
    Ok(#(origin, call)) if call == input.arguments ->
      case origin {
        "" -> Ok(input)
        _ -> Ok(Input(..input, origin: Some(origin)))
      }
    Ok(_) | Error(_) -> Error(OtherCall)
  }
}

fn card(
  action: String,
  origin: String,
  fields: List(#(String, Json)),
  input: Input,
) -> String {
  json.to_string(
    json.object(
      list.append([#("action", json.string(action)), ..fields], [
        #("origin", json.string(origin)),
        #("call", json.string(input.arguments)),
      ]),
    ),
  )
}

/// The page as the person is told of it, its stored password hidden.
type Page {
  Page(url: String, origin: String, label: String)
}

fn element(page: Page) -> List(#(String, Json)) {
  [#("label", json.string(page.label)), #("page", json.string(page.url))]
}

fn look(ports: Ports, input: Input, ref: Int) -> Result(Page, Output) {
  let script = commands.describe(input.conversation, ref)
  use printed <- result.try(handler.run(ports, script, step_seconds, []))
  let decoder = {
    use url <- decode.field("url", decode.string)
    use origin <- decode.field("origin", decode.string)
    use label <- decode.field("label", decode.string)
    decode.success(Page(url:, origin:, label:))
  }
  use page <- result.try(handler.parsed(printed, decoder))
  use Nil <- result.try(case page.origin {
    "null" | "" -> Error(Refused("no web page is open: call browser_open"))
    _ -> Ok(Nil)
  })
  use passwords <- result.map(case domain.origin(page.url) {
    Error(_) -> Ok([])
    Ok(_) -> handler.stored_for(ports, page.url)
  })
  // Hidden first, then cut: a cut password would not be found.
  let shown = fn(text) {
    string.slice(redaction.redact(text, passwords), 0, shown_limit)
  }
  Page(..page, url: shown(page.url), label: shown(page.label))
}
