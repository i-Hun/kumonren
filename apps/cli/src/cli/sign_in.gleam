//// Signing in: the person does it in the browser, or hands over a token or a
//// key on standard input, so that no secret stands on a command line.

import cli/api
import cli/command
import cli/config
import cli/exit
import cli/hub.{type Hub, Hub}
import cli/view
import ffi
import gleam/dynamic/decode.{type Decoder}
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import input

/// Why nobody is signed in.
pub type Failure {
  NotAnAddress(url: String)
  /// A token or a code would go in the open.
  NotEncrypted(url: String)
  NothingEntered
  CompanyRequired
  InvalidBrowserCode
  FromHub(hub.Failure)
  Kept(config.Missing)
}

/// How this installation signs people in.
type Way {
  LocalToken
  Company(terminal_path: String)
}

pub fn run(url: String, with: command.With) -> Result(String, Failure) {
  let url = config.without_slash(url)
  use Nil <- result.try(safe(url))
  let nobody = Hub(url, hub.Nobody)
  use way <- result.try(way(nobody, ffi.trust.system))
  use signed <- result.try(case with, way {
    command.Key, LocalToken | command.Key, Company(_) ->
      bearer(url, "Key for programs: ")
    command.OwnSignIn, LocalToken ->
      bearer(url, "Token of the local user (KUMONREN_TOKEN): ")
    command.OwnSignIn, Company(path) -> in_browser(url, path)
  })
  config.save(signed) |> result.map_error(Kept)
}

/// HTTPS, except on this computer.
pub fn safe(url: String) -> Result(Nil, Failure) {
  case uri.parse(url) {
    Ok(uri.Uri(scheme: Some("https"), host: Some(host), ..)) if host != "" ->
      Ok(Nil)
    Ok(uri.Uri(scheme: Some("http"), host: Some(host), ..)) ->
      case host {
        "localhost" | "127.0.0.1" | "::1" -> Ok(Nil)
        _ -> Error(NotEncrypted(url))
      }
    _ -> Error(NotAnAddress(url))
  }
}

/// Whether the hub signs in one local user with a token, and no company.
pub fn local(url: String) -> Result(Bool, Failure) {
  use way <- result.map(way(Hub(url, hub.Nobody), ffi.trust.system))
  case way {
    LocalToken -> True
    Company(_) -> False
  }
}

fn way(hub: Hub, trust: ffi.Authorities) -> Result(Way, Failure) {
  let answer = {
    use body <- result.try(hub.call_trusting(hub, api.Ways, "", [], trust))
    hub.read(body, way_decoder(), "the ways to sign in")
  }
  result.map_error(answer, FromHub)
}

fn way_decoder() -> Decoder(Way) {
  use kind <- decode.field("kind", decode.string)
  case kind {
    "token" -> decode.success(LocalToken)
    "company" -> {
      use path <- decode.field("terminal_path", decode.string)
      // Anything else could lead the person to sign in at another host.
      case path {
        "/" <> _ -> decode.success(Company(path))
        _ -> decode.failure(LocalToken, "a path of the hub")
      }
    }
    _ -> decode.failure(LocalToken, "a way to sign in")
  }
}

fn entered(prompt: String) -> Result(String, Failure) {
  case input.input(prompt:) |> result.map(string.trim) {
    Ok("") | Error(Nil) -> Error(NothingEntered)
    Ok(text) -> Ok(text)
  }
}

/// A key is no person: the hub says so to a good one, and `401` to a bad one.
fn bearer(url: String, prompt: String) -> Result(Hub, Failure) {
  use token <- result.try(entered(prompt))
  let signed = Hub(url, hub.Bearer(token))
  case hub.call(signed, api.Me, "", []) {
    Ok(_) -> Ok(signed)
    Error(failure) ->
      case failure {
        hub.Denied(401, "not_for_keys") -> Ok(signed)
        hub.Denied(..)
        | hub.SignedOut
        | hub.Unanswered(_)
        | hub.Unreadable(_) -> Error(FromHub(failure))
      }
  }
}

fn in_browser(url: String, path: String) -> Result(Hub, Failure) {
  browser_prompt(url, path)
  use cookie <- result.try(entered("Paste the code that the page shows: "))
  browser_session(url, cookie, ffi.trust.system)
}

/// A fresh company sign-in for team setup. Nothing is kept until setup also
/// checks the signed proof and administrator rights with the deployed hub.
pub fn verification(
  url: String,
  challenge: String,
  trust: ffi.Authorities,
) -> Result(#(Hub, String), Failure) {
  use way <- result.try(way(Hub(url, hub.Nobody), trust))
  case way {
    Company("/login/terminal" as path) -> {
      browser_prompt(url, path <> "?setup_verify=" <> challenge)
      use text <- result.try(
        ffi.read_secret("Paste the verification code from the page (hidden): ")
        |> result.replace_error(NothingEntered),
      )
      use #(cookie, proof) <- result.try(verification_code(string.trim(text)))
      use signed <- result.map(browser_session(url, cookie, trust))
      #(signed, proof)
    }
    LocalToken | Company(_) -> Error(CompanyRequired)
  }
}

fn verification_code(text: String) -> Result(#(String, String), Failure) {
  let alphabet =
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/_-=."
  case string.split_once(text, ".") {
    Ok(#(cookie, proof)) if cookie != "" && proof != "" ->
      case list.all(string.to_graphemes(text), string.contains(alphabet, _)) {
        True -> Ok(#(cookie, proof))
        False -> Error(InvalidBrowserCode)
      }
    _ -> Error(InvalidBrowserCode)
  }
}

fn browser_prompt(url: String, path: String) -> Nil {
  io.println("Open this address in a browser and sign in:")
  io.println("  " <> view.clean(url <> path))
}

fn browser_session(
  url: String,
  cookie: String,
  trust: ffi.Authorities,
) -> Result(Hub, Failure) {
  let asking = Hub(url, hub.Session(cookie, ""))
  let answer = {
    use body <- result.try(hub.call_trusting(asking, api.Me, "", [], trust))
    hub.read(body, decode.at(["form_key"], decode.string), "who is signed in")
  }
  case answer {
    Ok(form_key) -> Ok(Hub(url, hub.Session(cookie, form_key)))
    Error(failure) -> Error(FromHub(failure))
  }
}

/// Ends the session at the hub, where there is one, and forgets the sign-in.
pub fn out(signed: Option(Hub)) -> Result(Nil, Failure) {
  use Nil <- result.try(case signed {
    Some(found) ->
      case found.auth {
        hub.Session(..) -> end(found)
        hub.Bearer(_) | hub.Nobody -> Ok(Nil)
      }
    None -> Ok(Nil)
  })
  config.forget() |> result.map_error(Kept)
}

/// A session that is over already needs no end.
fn end(hub: Hub) -> Result(Nil, Failure) {
  case hub.call(hub, api.SignOut, "", []) {
    Ok(_) -> Ok(Nil)
    Error(failure) ->
      case failure {
        hub.SignedOut -> Ok(Nil)
        hub.Denied(..) | hub.Unanswered(_) | hub.Unreadable(_) ->
          Error(FromHub(failure))
      }
  }
}

pub fn describe(failure: Failure) -> String {
  case failure {
    NotAnAddress(url) -> "Not an address of a hub: " <> url
    NotEncrypted(url) -> "Use https for " <> url <> "."
    NothingEntered -> "Nothing was entered."
    CompanyRequired -> "Team verification requires company sign-in."
    InvalidBrowserCode ->
      "Paste the fresh terminal verification code, not an existing session."
    FromHub(failure) -> hub.describe(failure)
    Kept(missing) -> "The sign-in was not kept: " <> string.inspect(missing)
  }
}

pub fn exit_code(failure: Failure) -> exit.Code {
  case failure {
    NotAnAddress(..) | NotEncrypted(..) | NothingEntered | InvalidBrowserCode ->
      exit.Usage
    FromHub(failure) -> hub.exit_code(failure)
    Kept(..) | CompanyRequired -> exit.Refused
  }
}
