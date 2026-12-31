//// A small client of the Kubernetes API, for the objects of one namespace.
//// Every call has its own connection, so nothing has to watch over one.

import gleam/bit_array
import gleam/bool
import gleam/dynamic/decode
import gleam/erlang/process.{type Selector}
import gleam/http.{type Method}
import gleam/json.{type Json}
import gleam/result
import gleam/string
import gluegun/client
import gluegun/connection.{type Connection, type Protocol}
import gluegun/error.{type GluegunError}
import gluegun/message
import gluegun/response
import gluegun/tls
import gluegun/websocket.{type Socket}
import sandbox/domain.{type Command}
import sandbox/kubernetes/command
import simplifile

/// Where the API is and as whom to ask.
pub type Api {
  Api(
    host: String,
    port: Int,
    /// Directory with `ca.crt` and `token` of the service account.
    account: String,
    namespace: String,
  )
}

/// An answer with any status, a refusal too.
pub type Answer {
  Answer(status: Int, body: String)
}

/// Why there is no answer. After `NoToken` nothing was sent.
pub type Failure {
  /// The outcome is unknown.
  NoAnswer(detail: String)
  NoToken
}

/// Why a command gave no result.
pub type ExecFailure {
  /// These two mean that the command did not run.
  NotConnected(Failure)
  NotUpgraded(Answer)
  /// It ran, perhaps not to its end.
  Lost
}

/// A call takes up to 10 seconds: these two together.
const connect_ms = 3000

const answer_ms = 7000

const json_type = "application/json"

/// Proxies on the way close a connection that is silent for long.
const ping_ms = 15_000

/// One object, or a list with a label in the query of `path`.
pub fn get(api: Api, path: String) -> Result(Answer, Failure) {
  call(api, http.Get, address(api, path), json_type, <<>>)
}

/// A 409 is an `Answer` too: the object is there already.
pub fn create(api: Api, path: String, object: Json) -> Result(Answer, Failure) {
  call(api, http.Post, address(api, path), json_type, bytes(object))
}

/// Changes the fields that `object` names. A null takes one away.
pub fn change(api: Api, path: String, object: Json) -> Result(Answer, Failure) {
  let kind = "application/merge-patch+json"
  call(api, http.Patch, address(api, path), kind, bytes(object))
}

pub fn read_lease(api: Api, name: String) -> Result(Answer, Failure) {
  call(api, http.Get, leases(api) <> "/" <> name, json_type, <<>>)
}

/// A 409 means that another one was faster.
pub fn create_lease(api: Api, object: Json) -> Result(Answer, Failure) {
  call(api, http.Post, leases(api), json_type, bytes(object))
}

/// A 409 means that somebody changed the version that `object` names.
pub fn replace_lease(
  api: Api,
  name: String,
  object: Json,
) -> Result(Answer, Failure) {
  let path = leases(api) <> "/" <> name
  call(api, http.Put, path, json_type, bytes(object))
}

fn leases(api: Api) -> String {
  "/apis/coordination.k8s.io/v1/namespaces/" <> api.namespace <> "/leases"
}

fn bytes(object: Json) -> BitArray {
  bit_array.from_string(json.to_string(object))
}

/// Kubernetes only begins the deletion: the object may still be there for a
/// while.
pub fn delete(api: Api, path: String) -> Result(Answer, Failure) {
  call(api, http.Delete, address(api, path), json_type, <<>>)
}

fn call(
  api: Api,
  method: Method,
  address: String,
  kind: String,
  body: BitArray,
) -> Result(Answer, Failure) {
  use connection, _, headers <- connected(api)
  {
    use timeout <- result.try(connection.milliseconds(answer_ms))
    use answer <- result.try(
      client.new(method, address)
      |> client.with_headers([#("content-type", kind), ..headers])
      |> client.with_body(body)
      |> client.with_timeout(timeout)
      |> client.send(connection:),
    )
    use body <- result.map(response.body_text(answer))
    Answer(status: response.status(answer), body:)
  }
  |> result.map_error(no_answer)
}

/// Runs a command in the pod and returns what it printed. `limit_ms` holds for
/// all of it, `limit_bytes` for the output.
pub fn exec(
  api: Api,
  pod: String,
  command: Command,
  proxy proxy: String,
  limit_ms limit_ms: Int,
  limit_bytes limit_bytes: Int,
) -> Result(BitArray, ExecFailure) {
  let late = process.new_subject()
  let timer = process.send_after(late, limit_ms, Late)
  let events =
    process.new_selector()
    |> process.select(late)
    |> message.select(Gun)
  let outcome =
    connected(api, fn(connection, protocol, headers) {
      let path = "pods/" <> pod <> "/exec?" <> command.query(command, proxy:)
      Ok({
        let upgraded =
          upgrade(connection, protocol, address(api, path), headers)
        use socket <- result.try(upgraded)
        use _ <- result.try(
          websocket.send_binary(socket, command.input(command))
          |> result.replace_error(Lost),
        )
        collect(socket, events, <<>>, limit_bytes)
      })
    })
  // The caller lives on, so its mailbox must not keep the message.
  process.cancel_timer(timer)
  let _ = process.receive(late, 0)
  outcome |> result.map_error(NotConnected) |> result.flatten
}

type Event {
  Late
  Gun(Result(message.Event, GluegunError))
}

fn upgrade(
  connection: Connection,
  protocol: Protocol,
  path: String,
  headers: List(#(String, String)),
) -> Result(Socket, ExecFailure) {
  let unanswered = fn(error) { NotConnected(no_answer(error)) }
  use timeout <- result.try(
    connection.milliseconds(answer_ms) |> result.map_error(unanswered),
  )
  let options =
    websocket.upgrade_options()
    |> websocket.with_subprotocols([command.protocol])
  use stream <- result.try(
    websocket.upgrade(connection, protocol, path, headers, options)
    |> result.map_error(unanswered),
  )
  case websocket.await_upgrade(connection, stream, timeout) {
    Ok(handshake) ->
      Ok(websocket.from_upgrade(connection:, stream:, handshake:, timeout:))
    // An ordinary answer instead. The status is lost here, but Kubernetes
    // repeats it in the body.
    Error(error.InvalidMessage(_)) ->
      message.await_body(connection, stream, timeout)
      |> result.map_error(unanswered)
      |> result.try(refused_upgrade)
    Error(error) -> Error(unanswered(error))
  }
}

fn refused_upgrade(body: BitArray) -> Result(a, ExecFailure) {
  let answer = {
    use body <- result.try(bit_array.to_string(body))
    json.parse(body, decode.at(["code"], decode.int))
    |> result.map(Answer(_, body))
    |> result.replace_error(Nil)
  }
  case answer {
    Ok(answer) -> Error(NotUpgraded(answer))
    Error(Nil) -> Error(NotConnected(NoAnswer("exec was refused")))
  }
}

fn collect(
  socket: Socket,
  events: Selector(Event),
  printed: BitArray,
  limit: Int,
) -> Result(BitArray, ExecFailure) {
  case process.selector_receive_forever(events) {
    Gun(Ok(message.StreamMessage(envelope))) ->
      case websocket.record_frame(socket, envelope) {
        Ok(message.Binary(frame)) ->
          case command.read(printed, frame, limit:) {
            command.More(printed:) -> collect(socket, events, printed, limit)
            command.Finished(printed:) -> Ok(printed)
            command.Lost -> Error(Lost)
          }
        Ok(message.Ping(_)) | Ok(message.Pong(_)) ->
          collect(socket, events, printed, limit)
        _ -> Error(Lost)
      }
    // Late, closed or broken.
    Late | Gun(_) -> Error(Lost)
  }
}

/// Opens a connection, hands it over with the headers that name us, and closes
/// it whatever happened.
fn connected(
  api: Api,
  next: fn(Connection, Protocol, List(#(String, String))) -> Result(a, Failure),
) -> Result(a, Failure) {
  // Read at every call, because Kubernetes replaces the token.
  use token <- result.try(
    simplifile.read(api.account <> "/token") |> result.replace_error(NoToken),
  )
  let token = string.trim(token)
  use <- bool.guard(token == "", Error(NoToken))
  use #(timeout, options) <- result.try(
    options(api) |> result.map_error(no_answer),
  )
  use connection <- result.try(
    connection.open(options, host: api.host, port: api.port)
    |> result.map_error(no_answer),
  )
  let outcome = {
    use protocol <- result.try(
      connection.await_up(connection, timeout) |> result.map_error(no_answer),
    )
    next(connection, protocol, [#("authorization", "Bearer " <> token)])
  }
  let _ = connection.terminate(connection)
  outcome
}

fn options(
  api: Api,
) -> Result(#(connection.Timeout, connection.ConnectOptions), GluegunError) {
  use timeout <- result.try(connection.milliseconds(connect_ms))
  use ping <- result.map(connection.milliseconds(ping_ms))
  let trust =
    tls.options()
    |> tls.with_verify(tls.VerifyPeer)
    |> tls.with_versions([tls.TlsV13, tls.TlsV12])
    |> tls.with_cacertfile(api.account <> "/ca.crt")
  let options =
    connection.options()
    |> connection.with_transport(connection.Tls)
    |> connection.with_tls_options(trust)
    |> connection.with_protocols([connection.Http1])
    |> connection.with_websocket_keepalive(ping)
  #(timeout, options)
}

fn address(api: Api, path: String) -> String {
  "/api/v1/namespaces/" <> api.namespace <> "/" <> path
}

/// Only errors of the network keep their text: the others may repeat a part of
/// the request, and with it the token.
fn no_answer(error: GluegunError) -> Failure {
  NoAnswer(case error {
    error.Timeout -> "no answer in time"
    error.ConnectionDown(reason) -> "connection lost: " <> reason
    error.ConnectionError(reason) -> "no connection: " <> reason
    error.StreamError(_)
    | error.InvalidOptions(_)
    | error.InvalidMessage(_)
    | error.UnsupportedFeature(_)
    | error.ErlangError(_)
    | error.DecodeError(_) -> "the request failed"
  })
}
