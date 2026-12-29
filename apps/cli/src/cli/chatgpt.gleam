//// `kumonren chatgpt DIR`: the person of this installation signs in with their
//// ChatGPT account, and the access token is renewed for as long as this runs.
//// The tokens stay in DIR, readable by its owner alone; the model gateway sees
//// only `DIR/serve`.

import cli/chatgpt_files as files
import cli/chatgpt_grant.{type Kept, type Provider, Kept} as grant
import cli/chatgpt_provider as calls
import cli/config
import cli/exit
import cli/sign_in
import ffi
import gleam/bool
import gleam/erlang/process
import gleam/int
import gleam/io
import gleam/option
import gleam/result
import gleam/string
import gleam/uri
import input
import simplifile

/// How long the person has to finish in the browser.
const browser_ms = 300_000

/// A token is renewed this long before it ends.
const early_s = 600

const retry_s = 60

/// The longest one sleep before the wall clock is read again.
const look_ms = 60_000

pub type Failure {
  /// Not the installation of one person on this computer.
  NotPersonal(why: String)
  /// The hub could not be asked whom it signs in.
  HubSilent(url: String)
  NotAgreed
  Refused(grant.Refusal)
  /// The sign-in is over: the person has to sign in again.
  SignedOut(code: String)
  Unanswered
  PortTaken(port: Int)
  NotKept(path: String)
}

/// A token in the file of the gateway, good for this many seconds.
pub type Served {
  Served(email: String, expires_in: Int)
}

/// The command: sign in where needed, then renew until stopped.
pub fn run(directory: String) -> exit.Code {
  let provider = grant.openai()
  case served(provider, directory, True) {
    Ok(served) -> keep(provider, directory, served)
    Error(failure) -> failed(failure)
  }
}

/// The sign-in without the renewal, for the setup. Nobody can agree to the
/// terms when `interactive` is false.
pub fn once(directory: String, interactive: Bool) -> Result(Nil, Failure) {
  served(grant.openai(), directory, interactive)
  |> result.replace(Nil)
}

fn served(
  provider: Provider,
  directory: String,
  interactive: Bool,
) -> Result(Served, Failure) {
  use Nil <- result.try(personal())
  use kept <- result.try(files.load(directory) |> kept_file)
  case kept.refresh_token {
    "" -> {
      use Nil <- result.try(case interactive {
        True -> agreed()
        False -> Error(NotAgreed)
      })
      sign_in(provider, directory, kept, fn(address) {
        io.println("Open this address in a browser on this computer:")
        io.println("  " <> address)
      })
    }
    _ -> renew(provider, directory)
  }
}

pub fn run_sign_out(directory: String) -> exit.Code {
  case sign_out(grant.openai(), directory) {
    Ok(True) -> {
      io.println("Signed out.")
      exit.Success
    }
    Ok(False) -> {
      io.println(
        "The tokens are deleted here, but OpenAI did not confirm the end of the session. Disconnect Kumonren in the settings of ChatGPT.",
      )
      exit.NoAnswer
    }
    Error(failure) -> failed(failure)
  }
}

/// The terms of OpenAI allow the plan of a person only for what that person
/// asks, so this is an installation on this computer with one local user.
fn personal() -> Result(Nil, Failure) {
  use hub <- result.try(
    config.load()
    |> result.replace_error(NotPersonal("sign in with `kumonren login` first")),
  )
  one_person(hub.url)
}

/// Whether the hub at `url` is on this computer and signs in one local user.
pub fn one_person(url: String) -> Result(Nil, Failure) {
  let host =
    uri.parse(url)
    |> result.map(fn(address) { option.unwrap(address.host, "") })
  use <- bool.guard(
    host != Ok("127.0.0.1") && host != Ok("localhost"),
    Error(NotPersonal("the hub at " <> url <> " is not on this computer")),
  )
  case sign_in.local(url) {
    Ok(True) -> Ok(Nil)
    Ok(False) -> Error(NotPersonal("this hub signs in the people of a company"))
    Error(_) -> Error(HubSilent(url))
  }
}

fn agreed() -> Result(Nil, Failure) {
  io.println(
    "Everything this installation asks a model, its timed work and its programs included, will use your ChatGPT plan and its limits. Only you may use it: do not let other people or a team chat give it work.",
  )
  case input.input(prompt: "Type yes to continue: ") {
    Ok(answer) ->
      case string.trim(answer) {
        "yes" -> Ok(Nil)
        _ -> Error(NotAgreed)
      }
    Error(Nil) -> Error(NotAgreed)
  }
}

/// Signs in through the browser and serves the first token. `browse` shows the
/// address to the person.
pub fn sign_in(
  provider: Provider,
  directory: String,
  kept: Kept,
  browse: fn(String) -> Nil,
) -> Result(Served, Failure) {
  // The id of the host is kept before the first sign-in.
  use Nil <- result.try(files.save(directory, kept) |> kept_file)
  let attempt = grant.new_attempt()
  let browse = fn() { browse(grant.authorize_url(provider, kept, attempt)) }
  use query <- result.try(
    calls.callback(
      provider.port,
      attempt.state,
      within_ms: browser_ms,
      then: browse,
    )
    |> result.map_error(fn(failure) {
      case failure {
        calls.PortTaken -> PortTaken(provider.port)
        calls.NotCalled -> Unanswered
      }
    }),
  )
  use #(code, client_id) <- result.try(
    grant.callback(query, kept, attempt) |> result.map_error(Refused),
  )
  // The registration is kept at once, so that a second try reuses it.
  let kept = Kept(..kept, client_id:)
  use Nil <- result.try(files.save(directory, kept) |> kept_file)
  use body <- result.try(
    calls.post(
      provider.token,
      grant.exchange_form(provider, client_id, code, attempt),
    )
    |> result.map_error(no_reply),
  )
  use tokens <- result.try(grant.tokens(body, "") |> result.map_error(Refused))
  use keys <- result.try(calls.get(provider.keys) |> result.map_error(no_reply))
  use #(subject, email) <- result.try(
    grant.identity(
      tokens.id_token,
      keys,
      provider,
      client_id,
      attempt.nonce,
      now_s: ffi.wall_ms() / 1000,
    )
    |> result.map_error(Refused),
  )
  use <- bool.guard(
    kept.subject != "" && kept.subject != subject,
    Error(Refused(grant.Untrusted("another account"))),
  )
  use Nil <- result.try(
    grant.granted(tokens.scope, renewal: False) |> result.map_error(Refused),
  )
  serve(directory, Kept(..kept, subject:, email:), tokens)
}

/// Renews the token with the kept refresh token.
pub fn renew(provider: Provider, directory: String) -> Result(Served, Failure) {
  use kept <- result.try(files.load(directory) |> kept_file)
  use <- bool.guard(kept.refresh_token == "", Error(SignedOut("signed_out")))
  case calls.post(provider.token, grant.refresh_form(kept)) {
    Ok(body) -> {
      let kept = grant.rotated(kept, body)
      use Nil <- result.try(files.save(directory, kept) |> kept_file)
      use tokens <- result.try(
        grant.tokens(body, kept.id_token) |> result.map_error(Refused),
      )
      use Nil <- result.try(
        grant.granted(tokens.scope, renewal: True) |> result.map_error(Refused),
      )
      serve(directory, kept, tokens)
    }
    // The provider will never accept this refresh token again.
    Error(calls.Ended(code)) -> {
      use Nil <- result.try(files.forget(directory, kept) |> kept_file)
      Error(SignedOut(code))
    }
    Error(calls.Silent) -> Error(Unanswered)
  }
}

/// Ends the session at the provider and deletes the tokens here. `False`: the
/// provider did not confirm it.
pub fn sign_out(
  provider: Provider,
  directory: String,
) -> Result(Bool, Failure) {
  // Nothing to end is not said to be ended: the directory may be mistyped.
  let record = files.record_file(directory)
  use <- bool.guard(
    simplifile.is_file(record) != Ok(True),
    Error(NotKept(record)),
  )
  use kept <- result.try(files.load(directory) |> kept_file)
  let confirmed =
    kept.refresh_token == ""
    || result.is_ok(calls.post(provider.revoke, grant.revoke_form(kept)))
  use Nil <- result.map(files.forget(directory, kept) |> kept_file)
  confirmed
}

fn kept_file(done: Result(a, files.NotKept)) -> Result(a, Failure) {
  result.map_error(done, fn(failure) { NotKept(failure.path) })
}

fn keep(provider: Provider, directory: String, served: Served) -> exit.Code {
  io.println(
    "Signed in"
    <> case served.email {
      "" -> ""
      email -> " as " <> email
    }
    <> ". The token is renewed while this runs; stop with Ctrl-C.",
  )
  wait(provider, directory, due_ms(served))
}

fn due_ms(served: Served) -> Int {
  ffi.wall_ms() + int.max(served.expires_in - early_s, retry_s) * 1000
}

/// How long to sleep before the clock is read again, 0 when `due_ms` is reached.
/// Timers stand still while the computer sleeps, the wall clock does not.
pub fn pause_ms(due_ms due_ms: Int, now_ms now_ms: Int) -> Int {
  int.clamp(due_ms - now_ms, min: 0, max: look_ms)
}

fn wait(provider: Provider, directory: String, due: Int) -> exit.Code {
  case pause_ms(due_ms: due, now_ms: ffi.wall_ms()) {
    0 -> {
      let renewed = {
        // A hub that began to sign in other people gets no new token.
        use Nil <- result.try(personal())
        renew(provider, directory)
      }
      case renewed {
        Ok(served) -> wait(provider, directory, due_ms(served))
        Error(failure) ->
          case passing(failure) {
            True -> {
              io.println_error(
                describe(failure) <> " Trying again in a minute.",
              )
              wait(provider, directory, ffi.wall_ms() + retry_s * 1000)
            }
            False -> failed(failure)
          }
      }
    }
    pause -> {
      process.sleep(pause)
      wait(provider, directory, due)
    }
  }
}

/// Whether a renewal that failed so may succeed later.
fn passing(failure: Failure) -> Bool {
  case failure {
    Unanswered | HubSilent(..) -> True
    NotPersonal(..)
    | NotAgreed
    | Refused(..)
    | SignedOut(..)
    | PortTaken(..)
    | NotKept(..) -> False
  }
}

/// The record with the new refresh token first: the provider takes the old one
/// no more. Then the token.
fn serve(
  directory: String,
  kept: Kept,
  tokens: grant.Tokens,
) -> Result(Served, Failure) {
  let record =
    Kept(..kept, id_token: tokens.id_token, refresh_token: tokens.refresh_token)
  use Nil <- result.try(files.save(directory, record) |> kept_file)
  use Nil <- result.map(
    files.serve(directory, tokens.access_token) |> kept_file,
  )
  Served(email: kept.email, expires_in: tokens.expires_in)
}

fn no_reply(failure: calls.NoReply) -> Failure {
  case failure {
    calls.Ended(code) -> SignedOut(code)
    calls.Silent -> Unanswered
  }
}

fn failed(failure: Failure) -> exit.Code {
  io.println_error(describe(failure))
  case failure {
    NotPersonal(..) | NotAgreed | PortTaken(..) -> exit.Usage
    Refused(..) | NotKept(..) -> exit.Refused
    SignedOut(..) -> exit.NotSignedIn
    Unanswered | HubSilent(..) -> exit.NoAnswer
  }
}

pub fn describe(failure: Failure) -> String {
  case failure {
    NotPersonal(why) ->
      "A ChatGPT plan serves one person on their own computer: " <> why <> "."
    HubSilent(url) -> "The hub at " <> url <> " does not answer."
    NotAgreed -> "Nothing was done."
    Refused(grant.Denied(code)) -> "OpenAI refused the sign-in: " <> code
    Refused(grant.Untrusted(what)) ->
      "The answer of OpenAI failed a check: " <> what
    Refused(grant.NoPlanScope) ->
      "The sign-in did not allow the use of your ChatGPT plan."
    SignedOut(code) ->
      "The sign-in is over (" <> code <> "). Run the command again to sign in."
    Unanswered -> "OpenAI did not answer."
    PortTaken(port) ->
      "Port " <> int.to_string(port) <> " on 127.0.0.1 is taken."
    NotKept(path) -> "Cannot read or write " <> path
  }
}
