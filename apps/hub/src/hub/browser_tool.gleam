//// The browser tools. Chromium runs in a second sandbox of the
//// person that only the hub drives: the model has no shell there, so a stored
//// password can be typed without the model seeing it.

import audit
import browser
import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/browser_approval
import hub/browser_setup.{type Browser}
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/history_api
import hub/model_choice
import hub/personal_tools
import hub/record
import hub/reply
import hub/sandbox_allowance
import hub/sandbox_record
import hub/send_reply
import hub/turn_access
import identity
import images
import mcp_vault
import models
import wisp.{type Response}

/// A sandbox may have to start first.
const start_ms = 100_000

/// The launcher did not say that the sandbox runs.
type NotStarted {
  NotStarted
}

/// The sandbox of the browser of a person.
pub fn box_name(person_id: String) -> String {
  let digest =
    crypto.hash(crypto.Sha256, bit_array.from_string(person_id))
    |> bit_array.base16_encode
  "w-" <> string.slice(string.lowercase(digest), 0, 32)
}

/// Every call checks again who asks: automation can join a turn.
pub fn run(context: Context, call: Call, denied: fn() -> Response) -> Response {
  let grant = call.grant
  use right <- turn_access.require_claim(context, grant)
  use <- bool.lazy_guard(right.team != None, denied)
  case context.browser {
    None -> denied()
    Some(setup) ->
      case
        personal_tools.interactive(
          context,
          grant.session_id,
          grant.turn_id,
          grant.written_agent != None,
        )
      {
        Error(_) -> reply.problem("try_again", 503)
        Ok(False) -> denied()
        Ok(True) -> serve(context, setup, call, right.person)
      }
  }
}

fn serve(
  context: Context,
  setup: Browser,
  call: Call,
  person: String,
) -> Response {
  let grant = call.grant
  use context <- model_choice.require(context, grant)
  let blind = models.image_tokens(context.route) == 0
  use <- bool.lazy_guard(blind && call.tool == browser.screenshot_tool, fn() {
    send_reply.done("this model cannot see images: use browser_read")
  })
  let name = box_name(person)
  // A call that was sent answers from its record, without a browser.
  use card <- browser_approval.asked(context, call)
  case sandbox_allowance.current(context, grant, None) {
    Error(sandbox_allowance.Unknown) -> reply.problem("try_again", 503)
    Ok(allowed) ->
      case start(setup, name, allowed.hosts) {
        Error(NotStarted) ->
          send_reply.done("the browser did not start: nothing was done")
        Ok(Nil) -> {
          let ports =
            browser.ports(
              box: fn(script, seconds) { look(setup, name, script, seconds) },
              login: login(context, setup, person, _),
            )
          let input =
            browser.input(
              tool: call.tool,
              arguments: call.arguments,
              conversation: grant.session_id,
            )
          let act = fn(input) {
            let output = browser.run_tool(ports, input)
            audit_sign_in(context, call, person, output)
            audit_step(context, call, person, output)
            #(output, fn() { answer(context, grant, output) })
          }
          browser_approval.run(context, call, card, ports, input, act)
        }
      }
  }
}

fn headers(setup: Browser) -> List(#(String, String)) {
  [#("authorization", "Bearer " <> setup.token)]
}

/// With the hosts of the agent: the browser reaches what its sandbox reaches.
fn start(
  setup: Browser,
  name: String,
  hosts: Option(List(String)),
) -> Result(Nil, NotStarted) {
  let body = case hosts {
    Some(hosts) ->
      json.object([#("hosts", json.array(hosts, json.string))])
      |> json.to_string
    None -> ""
  }
  let reply =
    ffi.http_request(
      ffi.HttpPut("application/json", bit_array.from_string(body)),
      url: setup.url <> "/v1/sandboxes/" <> name,
      headers: headers(setup),
      timeout_ms: start_ms,
    )
  case reply {
    Ok(#(200, _, _)) | Ok(#(204, _, _)) -> Ok(Nil)
    Ok(_) | Error(_) -> Error(NotStarted)
  }
}

/// A command with administrator credentials must not reset the host list.
fn look(
  setup: Browser,
  name: String,
  script: String,
  seconds: Int,
) -> Result(String, browser.BoxError) {
  let body =
    json.object([
      #("command", json.string(script)),
      #("timeout_seconds", json.int(seconds)),
    ])
    |> json.to_string
    |> bit_array.from_string
  let decoder = {
    use code <- decode.field("exit_code", decode.int)
    use timed_out <- decode.field("timed_out", decode.bool)
    use cut <- decode.field("cut", decode.bool)
    use text <- decode.field("output", decode.string)
    decode.success(#(code, timed_out || cut, text))
  }
  case
    ffi.http_post(
      url: setup.url <> "/v1/sandboxes/" <> name <> "/looks",
      headers: headers(setup),
      content_type: "application/json",
      body:,
      timeout_ms: { seconds + 10 } * 1000,
    )
  {
    Ok(#(200, _, reply)) ->
      case json.parse_bits(reply, decoder) {
        Ok(#(0, False, text)) -> Ok(text)
        Ok(_) | Error(_) -> Error(browser.outcome_unknown)
      }
    Ok(_) | Error(_) -> Error(browser.outcome_unknown)
  }
}

fn login(
  context: Context,
  setup: Browser,
  person: String,
  origin: String,
) -> Result(Option(#(String, String)), browser.LoginError) {
  case browser.find(context.database, person:, origin:) {
    Error(failure) -> {
      wisp.log_error("site sign-in: " <> string.inspect(failure))
      Error(browser.login_unavailable)
    }
    Ok(None) -> Ok(None)
    Ok(Some(stored)) ->
      mcp_vault.open_site_password(setup.vault, person, origin, stored.sealed)
      |> result.map(fn(password) { Some(#(stored.username, password)) })
      |> result.map_error(fn(failure) {
        wisp.log_error("site sign-in: " <> string.inspect(failure))
        browser.login_unavailable
      })
  }
}

fn audit_sign_in(
  context: Context,
  call: Call,
  person: String,
  output: browser.Output,
) -> Nil {
  use <- bool.guard(call.tool != browser.sign_in_tool, Nil)
  let outcome = case output {
    browser.Done(_) | browser.Shown(..) -> audit.Allowed
    browser.Refused(_) -> audit.Denied
    browser.Unknown -> audit.Unconfirmed
  }
  let target = "turn/" <> call.grant.turn_id
  record.keep(
    context,
    record.action(
      audit.Engine,
      Some(person),
      "browser.sign_in",
      target,
      outcome,
    ),
  )
}

/// A click or typing may change something at a site, often without a question:
/// the log keeps the host of the page it left the browser on, and no more of it.
fn audit_step(
  context: Context,
  call: Call,
  person: String,
  output: browser.Output,
) -> Nil {
  use name <- step_name(call.tool)
  let #(outcome, host) = case output {
    browser.Done(text) | browser.Shown(text, _) -> #(
      audit.Allowed,
      page_host(text),
    )
    browser.Refused(_) -> #(audit.Denied, None)
    browser.Unknown -> #(audit.Unconfirmed, None)
  }
  let target = "turn/" <> call.grant.turn_id
  let entry = record.action(audit.Engine, Some(person), name, target, outcome)
  let facts = case host {
    None -> entry.facts
    Some(host) ->
      dict.insert(entry.facts, "host", sandbox_record.host_fact(host))
  }
  record.keep(context, audit.Action(..entry, facts:))
}

fn step_name(tool: String, then: fn(String) -> Nil) -> Nil {
  case tool {
    "browser_click" -> then("browser.click")
    "browser_type" -> then("browser.type")
    _ -> Nil
  }
}

/// As the rules of hosts write it: the port is named unless it is 443.
fn page_host(printed: String) -> Option(String) {
  option.from_result({
    use url <- result.try(
      json.parse(printed, decode.at(["url"], decode.string))
      |> result.replace_error(Nil),
    )
    use uri <- result.try(uri.parse(url))
    use host <- result.try(option.to_result(uri.host, Nil))
    case uri.port, uri.scheme {
      Some(443), _ | None, Some("https") -> Ok(host)
      Some(port), _ -> Ok(host <> ":" <> int.to_string(port))
      None, _ -> Ok(host <> ":80")
    }
  })
}

fn answer(
  context: Context,
  grant: identity.Grant,
  output: browser.Output,
) -> Response {
  case output {
    browser.Done(text) | browser.Refused(text) -> send_reply.done(text)
    browser.Unknown -> send_reply.unknown()
    browser.Shown(text, image) -> show(context, grant, text, image)
  }
}

/// The image is kept for the turn, as one that the engine sends.
fn show(
  context: Context,
  grant: identity.Grant,
  text: String,
  content: BitArray,
) -> Response {
  let shown = fn(kept: Result(images.Kept, images.Refusal)) {
    case kept {
      Ok(kept) ->
        reply.ok(
          [
            #("state", json.string("done")),
            #("content", json.string(text)),
            #("image", json.string(kept.sha256)),
          ],
          200,
        )
      Error(images.TooMany) ->
        send_reply.done(
          "the screenshot cannot be shown: this task has shown as many images as it may",
        )
      Error(images.NotAnImage) | Error(images.TooLarge) ->
        send_reply.done("the screenshot cannot be shown: use browser_read")
      Error(images.TryAgain) -> reply.problem("try_again", 503)
      Error(images.Failed(detail:)) -> reply.defect("images: " <> detail)
    }
  }
  case
    images.upload(
      context.database,
      context.bucket,
      turn_id: grant.turn_id,
      content:,
    )
  {
    Error(refusal) -> shown(Error(refusal))
    Ok(uploaded) -> {
      use transaction, _ <- history_api.with_claim(context, grant, shown)
      Ok(images.keep(transaction, uploaded))
    }
  }
}

/// The tools of the grant that this module serves.
pub fn serves(tool: String) -> Bool {
  list.contains(browser.tools, tool)
}
