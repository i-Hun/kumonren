//// Public entry of the browser module. Other packages import only this file.
////
//// The tools of a browser that only the hub drives, and the sign-ins that a
//// person stores for it. The hub seals the passwords: none is stored or listed
//// here in the clear.

import browser/domain
import browser/ports
import browser/postgres
import browser/run_tool/handler
import browser/run_tool/preview
import gleam/option.{type Option, None}
import gleam/result
import pog
import storage

/// The names of the tools, as the model calls them.
pub const tools = [
  "browser_open", "browser_read", "browser_click", "browser_type",
  "browser_screenshot", "browser_sign_in",
]

pub const screenshot_tool = "browser_screenshot"

pub const sign_in_tool = "browser_sign_in"

pub type Ports =
  ports.Ports

pub fn ports(
  box box: fn(String, Int) -> Result(String, BoxError),
  login login: fn(String) -> Result(Option(#(String, String)), LoginError),
) -> Ports {
  ports.Ports(box:, login:)
}

pub type BoxError =
  ports.BoxError

pub const outcome_unknown = ports.OutcomeUnknown

pub type LoginError =
  ports.LoginError

pub const login_unavailable = ports.LoginUnavailable

pub type Input =
  handler.Input

pub fn input(
  tool tool: String,
  arguments arguments: String,
  conversation conversation: String,
) -> Input {
  handler.Input(tool:, arguments:, conversation:, origin: None)
}

/// What became of a call.
pub type Output {
  Done(text: String)
  Shown(text: String, image: BitArray)
  Refused(text: String)
  Unknown
}

pub fn run_tool(ports: Ports, input: Input) -> Output {
  output(handler.handle(ports, input))
}

fn output(done: handler.Output) -> Output {
  case done {
    handler.Done(text) -> Done(text)
    handler.Shown(text, image) -> Shown(text, image)
    handler.Refused(text) -> Refused(text)
    handler.Unknown -> Unknown
  }
}

/// What a person is shown before they allow the call, as JSON. It never holds
/// a password. An `Output` says why there is nothing to ask about.
pub fn preview(ports: Ports, input: Input) -> Result(String, Output) {
  preview.handle(ports, input) |> result.map_error(output)
}

/// A yes was given for another call.
pub type OtherCall =
  preview.OtherCall

pub const other_call = preview.OtherCall

/// The call as the person who saw `card` allowed it: on that origin only.
pub fn approved(input: Input, card: String) -> Result(Input, OtherCall) {
  preview.approved(input, card)
}

pub type Refusal {
  BadAddress
  BadUsername
  BadPassword
  /// The person has as many sign-ins as one may have.
  TooMany
  NotStored(storage.Failure)
}

/// A stored sign-in without its secret.
pub type Login =
  postgres.Login

/// A stored password as it stands in the table.
pub type Sealed =
  postgres.Sealed

/// Checks what a person wants to store and gives the origin it is for.
pub fn check(
  address address: String,
  username username: String,
  password password: String,
) -> Result(String, Refusal) {
  use origin <- result.try(domain.origin(address) |> result.map_error(refusal))
  use Nil <- result.try(domain.username(username) |> result.map_error(refusal))
  use Nil <- result.map(domain.password(password) |> result.map_error(refusal))
  origin
}

/// The origin of an address, for a sign-in that is to be deleted.
pub fn origin(address: String) -> Result(String, Refusal) {
  domain.origin(address) |> result.map_error(refusal)
}

fn refusal(invalid: domain.Invalid) -> Refusal {
  case invalid {
    domain.BadAddress -> BadAddress
    domain.BadUsername -> BadUsername
    domain.BadPassword -> BadPassword
  }
}

/// Stores or replaces the sign-in of a person for an origin of `check`.
pub fn save(
  database: pog.Connection,
  person person: String,
  origin origin: String,
  username username: String,
  sealed sealed: BitArray,
) -> Result(Nil, Refusal) {
  case
    postgres.save(
      database,
      person,
      origin,
      username,
      sealed,
      domain.logins_per_person,
    )
  {
    Ok(True) -> Ok(Nil)
    Ok(False) -> Error(TooMany)
    Error(failure) -> Error(NotStored(failure))
  }
}

pub fn list(
  database: pog.Connection,
  person: String,
) -> Result(List(Login), storage.Failure) {
  postgres.list(database, person)
}

/// Whether there was one.
pub fn delete(
  database: pog.Connection,
  person person: String,
  origin origin: String,
) -> Result(Bool, storage.Failure) {
  postgres.delete(database, person, origin)
}

pub fn find(
  database: pog.Connection,
  person person: String,
  origin origin: String,
) -> Result(Option(Sealed), storage.Failure) {
  postgres.find(database, person, origin)
}

/// Deletes every sign-in of a person.
pub fn forget(
  transaction: pog.Connection,
  person: String,
) -> Result(Nil, storage.Failure) {
  postgres.forget(transaction, person)
}

/// Deletes the sign-ins of everybody, after a restore of a backup: a deleted one
/// must not come back. Gives how many there were.
pub fn forget_all(database: pog.Connection) -> Result(Int, storage.Failure) {
  postgres.forget_all(database)
}

/// Every sign-in of everybody, to seal them again.
pub fn all(database: pog.Connection) -> Result(List(Sealed), storage.Failure) {
  postgres.all(database)
}

/// Puts `sealed` in the place of `before`. `False` when the person has changed
/// the sign-in meanwhile.
pub fn replace(
  database: pog.Connection,
  before before: Sealed,
  sealed sealed: BitArray,
) -> Result(Bool, storage.Failure) {
  postgres.replace(database, before, sealed)
}
