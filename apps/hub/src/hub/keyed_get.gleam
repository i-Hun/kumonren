//// A sandbox names a grant; only the hub reads the bearer and checks the destination.

import api_keys
import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/company
import hub/keyed_answer
import hub/keyed_body
import hub/sandbox_record
import hub/skill_source
import identity
import pog
import rights.{type SessionRight}
import sandbox
import session_sandboxes
import sessions
import simplifile

pub type Request {
  Request(
    key: String,
    host: String,
    method: String,
    path: String,
    body: Option(String),
  )
}

pub type Reply {
  Reply(status: Int, body: Option(String))
}

pub opaque type Grant {
  Grant(
    key: String,
    host: String,
    methods: List(String),
    paths: List(String),
    fields: List(List(String)),
    people: List(String),
    teams: List(String),
    file: String,
  )
}

pub opaque type Checked {
  Checked(grant: Grant, request: Request)
}

pub type DispatchFailure {
  TransportUnknown
}

pub type Client {
  Client(
    grants: List(Grant),
    resolve: fn(String) -> List(List(Int)),
    read: fn(String) -> Result(String, simplifile.FileError),
    send: fn(Outgoing) -> Result(#(Int, Option(BitArray)), DispatchFailure),
  )
}

/// A checked request, with the key.
pub type Outgoing {
  Outgoing(
    url: String,
    host: String,
    token: String,
    method: String,
    body: Option(String),
    read_body: Bool,
  )
}

pub type Failure {
  Denied
  NeedsHuman
  Unavailable
}

pub type Review {
  Proceed
  HumanYes
}

const setting = "KUMONREN_SANDBOX_GRANTS_FILE"

/// The names of the granted keys.
pub fn keys(client: Client) -> List(String) {
  list.map(client.grants, fn(grant) { grant.key })
}

/// The client of an agent that these keys were taken from.
pub fn without(client: Client, keys: List(String)) -> Client {
  let kept = fn(grant: Grant) { !list.contains(keys, grant.key) }
  Client(..client, grants: list.filter(client.grants, kept))
}

pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Client, company.Problem) {
  use grants <- result.map(case get(setting) {
    None | Some("") -> Ok([])
    Some(path) ->
      simplifile.read(path)
      |> result.replace_error(company.Invalid(setting))
      |> result.try(parse)
  })
  Client(grants, ffi.addresses, simplifile.read, fn(out) {
    ffi.keyed_request(
      out.url,
      out.host,
      out.token,
      out.method,
      out.body,
      out.read_body,
      10_000,
    )
    |> result.replace_error(TransportUnknown)
  })
}

pub fn parse(text: String) -> Result(List(Grant), company.Problem) {
  let strings = decode.list(decode.string)
  let grant = {
    use key <- decode.field("key", decode.string)
    use host <- decode.field("host", decode.string)
    use methods <- decode.field("methods", strings)
    use paths <- decode.field("paths", strings)
    use people <- decode.field("people", strings)
    use teams <- decode.field("teams", strings)
    use file <- decode.field("token_file", decode.string)
    use fields <- decode.optional_field("response_fields", [], strings)
    let fields = list.map(fields, string.split(_, "."))
    decode.success(Grant(key, host, methods, paths, fields, people, teams, file))
  }
  let invalid = company.Invalid(setting)
  use grants <- result.try(
    json.parse(text, decode.list(grant)) |> result.replace_error(invalid),
  )
  let names = list.map(grants, fn(grant) { grant.key })
  case list.all(grants, valid) && list.unique(names) == names {
    True -> Ok(grants)
    False -> Error(invalid)
  }
}

const methods = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"]

fn valid(grant: Grant) -> Bool {
  grant.methods != []
  && list.all(grant.methods, list.contains(methods, _))
  && literal(grant.key)
  && sandbox_record.exact_host(grant.host)
  // A keyed request goes to one host over HTTPS.
  && !string.contains(grant.host, ":")
  && grant.paths != []
  && list.all(grant.paths, path)
  && list.all(grant.fields, list.all(_, fn(name) { name != "" }))
  && { grant.people != [] || grant.teams != [] }
  && grant.file != ""
}

const unreserved =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"

fn literal(part: String) -> Bool {
  part != ""
  && part != "."
  && part != ".."
  && list.all(string.to_graphemes(part), string.contains(unreserved, _))
}

fn path(text: String) -> Bool {
  case text {
    "/" -> True
    "/" <> rest -> list.all(string.split(rest, "/"), literal)
    _ -> False
  }
}

fn permits(grant: Grant, request: Request, right: SessionRight) -> Bool {
  grant.key == request.key
  && grant.host == request.host
  && list.contains(grant.methods, request.method)
  && list.contains(grant.paths, request.path)
  && {
    list.contains(grant.people, right.person)
    || case right.team {
      None -> False
      Some(team) -> list.contains(grant.teams, team)
    }
  }
}

/// A changed grant cannot use an earlier answer.
pub fn stamp(checked: Checked) -> String {
  let grant = checked.grant
  [
    json.string(grant.key),
    json.string(grant.host),
    json.string(grant.file),
    json.array(grant.methods, json.string),
    json.array(grant.paths, json.string),
    json.array(grant.fields, fn(path) { json.array(path, json.string) }),
    json.array(grant.people, json.string),
    json.array(grant.teams, json.string),
  ]
  |> json.preprocessed_array
  |> json.to_string
  |> bit_array.from_string
  |> crypto.hash(crypto.Sha256, _)
  |> bit_array.base16_encode
}

pub fn check(
  client: Client,
  request: Request,
  right: SessionRight,
  hosts: Option(List(String)),
) -> Result(Checked, Failure) {
  use <- bool.guard(
    !keyed_body.sound(request.method, request.body)
      || result.is_ok(api_keys.key_of_principal(right.person)),
    Error(Denied),
  )
  let allowed = case hosts {
    None -> True
    // A rule of the list may stand for the host, as `*.` does.
    Some(names) ->
      sandbox.both(Some(names), Some([request.host])) == Some([request.host])
  }
  use <- bool.guard(!allowed, Error(Denied))
  list.find(client.grants, permits(_, request, right))
  |> result.replace_error(Denied)
  |> result.map(Checked(_, request))
}

/// Reserve and release separately from DNS, file or TLS work.
pub fn dispatch(
  database: pog.Connection,
  operation_id: String,
  name: String,
  grant: identity.Grant,
  work: fn() -> Result(Reply, Failure),
) -> Result(Reply, Failure) {
  use <- owned
  let held =
    session_sandboxes.hold_command(
      database,
      operation_id,
      name,
      grant.turn_id,
      grant.session_id,
      grant.claim_number,
    )
  case held {
    Error(_) -> Error(Unavailable)
    Ok(None) -> Error(Denied)
    Ok(Some(id)) -> finish(database, id, bounded(12_000, work))
  }
}

pub fn finish(
  database: pog.Connection,
  id: String,
  outcome: Result(value, Failure),
) -> Result(value, Failure) {
  case session_sandboxes.finish(database, id) {
    Ok(change) if change == sessions.operation_changed -> outcome
    Ok(_) | Error(_) -> Error(Unavailable)
  }
}

pub fn owned(work: fn() -> Result(value, Failure)) -> Result(value, Failure) {
  let reply = process.new_subject()
  let owner = process.spawn_unlinked(fn() { process.send(reply, work()) })
  let monitor = process.monitor(owner)
  let answer =
    process.new_selector()
    |> process.select(reply)
    |> process.select_specific_monitor(monitor, fn(_) { Error(Unavailable) })
    |> process.selector_receive_forever
  process.demonitor_process(monitor)
  answer
}

pub fn bounded(
  limit_ms: Int,
  work: fn() -> Result(Reply, Failure),
) -> Result(Reply, Failure) {
  let reply = process.new_subject()
  let worker = process.spawn_unlinked(fn() { process.send(reply, work()) })
  let down =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(worker), fn(_) { Nil })
  case process.selector_receive(down, within: limit_ms) {
    Ok(Nil) ->
      case process.receive(reply, within: 0) {
        Ok(answer) -> answer
        Error(Nil) -> Error(Unavailable)
      }
    Error(Nil) -> {
      process.kill(worker)
      process.selector_receive_forever(down)
      Error(Unavailable)
    }
  }
}

pub fn run(
  client: Client,
  request: Request,
  right: SessionRight,
  hosts: Option(List(String)),
  review: fn() -> Result(Review, Failure),
) -> Result(Reply, Failure) {
  use checked <- result.try(check(client, request, right, hosts))
  use _ <- result.try(case request.method {
    "GET" | "HEAD" -> Ok(Nil)
    _ ->
      case review() {
        Ok(Proceed) -> Ok(Nil)
        Ok(HumanYes) -> Error(NeedsHuman)
        Error(failure) -> Error(failure)
      }
  })
  send_checked(client, checked)
}

pub fn reviewed_body(
  checked: Checked,
  body: String,
) -> Result(Checked, Failure) {
  let request = Request(..checked.request, body: Some(body))
  use <- bool.guard(
    !keyed_body.sound(request.method, request.body),
    Error(Denied),
  )
  // An endpoint could reflect private request bytes in any response field.
  Ok(Checked(Grant(..checked.grant, fields: []), request))
}

pub fn send_checked(
  client: Client,
  checked: Checked,
) -> Result(Reply, Failure) {
  let Checked(grant, request) = checked
  use address <- result.try(
    skill_source.checked_address(client.resolve(grant.host))
    |> result.replace_error(Denied),
  )
  use text <- result.try(
    client.read(grant.file) |> result.replace_error(Unavailable),
  )
  let token = string.trim_end(text)
  let valid =
    token != ""
    && string.code_unit_size(token) <= 8192
    && list.all(string.to_graphemes(token), string.contains(
      unreserved <> "+/=",
      _,
    ))
  use <- bool.guard(!valid, Error(Unavailable))
  let outgoing =
    Outgoing(
      url: "https://" <> address <> request.path,
      host: grant.host,
      token:,
      method: request.method,
      body: request.body,
      read_body: grant.fields != [],
    )
  use #(status, answer) <- result.map(
    client.send(outgoing) |> result.replace_error(Unavailable),
  )
  let body = case grant.fields {
    [] -> None
    paths -> option.then(answer, keyed_answer.filtered(_, paths, token))
  }
  Reply(status:, body:)
}
