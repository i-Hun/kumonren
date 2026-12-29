//// Bridges to packages without types. No logic of ours lives here.

import ffi/address
import ffi/aes
import ffi/application
import ffi/authorities
import ffi/clock
import ffi/cron
import ffi/database
import ffi/directory
import ffi/download
import ffi/ed25519
import ffi/grpc
import ffi/grpc_server
import ffi/http_messages
import ffi/inflate
import ffi/kept
import ffi/keyed_get
import ffi/memory
import ffi/oidc
import ffi/queue
import ffi/rsa
import ffi/secure_shell
import ffi/signal
import ffi/stdio
import ffi/terminal
import gleam/erlang/atom
import gleam/erlang/charlist
import gleam/erlang/process
import gleam/result
import gleam/string

pub type DirectoryFailure {
  DirectoryUnreadable(reason: String)
  NonUtf8Filename
}

/// All entries, or an error if even one name cannot be represented.
pub fn directory_names(path: String) -> Result(List(String), DirectoryFailure) {
  use why <- result.map_error(directory.names(path))
  case why {
    directory.Unreadable(reason) -> DirectoryUnreadable(atom.to_string(reason))
    directory.NotUtf8 -> NonUtf8Filename
  }
}

/// Runs a function when the VM is asked to stop. The VM waits until it returns.
pub const on_sigterm = signal.on_sigterm

/// Why the signal is not trapped.
pub type SignalFailure =
  signal.Failure

/// The reason as Elixir gave it.
pub const signal_failure_to_string = signal.failure_to_string

/// Ends the whole VM at once, with this exit code.
pub const halt = signal.halt

/// No public key or signature: the private key is not 32 bytes long.
pub type SigningFailure =
  ed25519.Failure

/// The public key of a private one, which is any 32 bytes.
pub const ed25519_public_key = ed25519.public_key

/// Takes the message and the private key. The signature has 64 bytes.
pub const ed25519_sign = ed25519.sign

/// Message, signature, public key. A key that is not 32 bytes verifies nothing.
pub const ed25519_verify = ed25519.verify

/// Takes the message, the signature, and the modulus and exponent of an RSA key
/// as big-endian bytes. Whether the signature is `RS256` of the message.
pub const rsa_verify_sha256 = rsa.verify_sha256

/// Why `kept` has no text.
pub type NotKept =
  kept.NotKept

/// Shares named text in memory across processes until a deadline in ms.
pub const keep = kept.keep

/// The text kept under a name and until when, unless that is over.
pub const kept = kept.kept

/// Sign-in at an OpenID Connect provider through `oidcc`.
pub const oidc_start = oidc.start

/// Why nothing keeps the settings of the provider. A provider that does not
/// answer is no such failure: `oidc_start` tries again until it does.
pub type OidcStartFailure =
  oidc.StartFailure

/// The reason as Erlang wrote it, for the log.
pub const oidc_start_failure_to_string = oidc.start_failure_to_string

/// One client of the provider that `oidc_start` got under this `name`. The last
/// three arguments make the caller's own errors: the provider said no, its
/// answer did not pass a check, or it gave no clear answer.
pub const oidc_client = oidc.client

/// Where the person signs in. Takes the scopes, the `state` that comes back,
/// the `nonce` that the token must hold and the verifier for PKCE.
pub const oidc_sign_in_url = oidc.sign_in_url

/// Reads the scopes that the provider says it knows. Takes its name.
pub const oidc_scopes_supported = oidc.scopes_supported

/// Exchanges the code of a finished sign-in. Takes the nonce and the verifier
/// of `oidc_sign_in_url`.
pub const oidc_exchange = oidc.exchange

/// Checks a refresh token with the provider for the expected subject.
pub const oidc_refresh = oidc.refresh

/// Why bytes were not sealed or not opened.
pub type SealFailure =
  aes.Failure

/// Encrypts with AES-256-GCM. Takes the bytes, a key of 32 bytes and what they
/// are about, which is bound to them but not kept. Equal bytes give another
/// result each time.
pub const aes_seal = aes.seal

/// Opens intact sealed bytes only with the original key and associated data.
pub const aes_open = aes.open

/// Convert only lost sockets that pog 4.1 cannot represent as a QueryError.
pub const connected = database.connected

/// Whether a connection of `pog` belongs to an open transaction.
pub const joined = database.joined

/// One connection of a pool of `pog` for work that may take long.
pub const held = database.held

pub const install_writer = database.install_writer

pub const writer = database.writer

/// The connections to one gRPC server.
pub type Channel =
  grpc.Channel

/// Why no channel was opened. A server that does not answer is no such failure:
/// the first call finds it out.
pub type GrpcOpenFailure =
  grpc.OpenFailure

/// The reason alone, without the name of the channel.
pub const grpc_open_failure_to_string = grpc.open_failure_to_string

/// PEM files. Both sides prove who they are.
pub type Certificates {
  Certificates(authority: String, certificate: String, key: String)
}

/// Why a gRPC call has no result. After `Timeout` or `Unreachable` the server
/// may still have done the work.
pub type Failure {
  /// The server answered with a status other than OK.
  Refused(status: Int, message: String)
  Timeout
  /// No connection, or it was lost before the server said how the call ended.
  Unreachable(detail: String)
}

/// Names a server for `call_grpc`. It does not wait for the server.
pub fn open_grpc(
  name name: String,
  host host: String,
  port port: Int,
  certificates certificates: Certificates,
) -> Result(Channel, GrpcOpenFailure) {
  let Certificates(authority, certificate, key) = certificates
  grpc.open(name, host, port, authority, certificate, key)
}

/// Why the server does not listen.
pub type GrpcServeFailure =
  grpc_server.StartFailure

/// The reason alone, without the address.
pub const grpc_serve_failure_to_string = grpc_server.start_failure_to_string

/// Answers unary gRPC calls over mutual TLS.
pub const serve_grpc = grpc_server.start

/// Sends one message and folds over the answers. `Ok` is the word of the server.
pub fn call_grpc(
  channel: Channel,
  path path: String,
  message message: BitArray,
  timeout_ms timeout_ms: Int,
  from state: state,
  with fold: fn(state, BitArray) -> state,
) -> Result(state, Failure) {
  // grpcbox writes to the mailbox of the caller, also after a timeout, so
  // each call gets a process of its own.
  let reply = process.new_subject()
  let caller =
    process.spawn_unlinked(fn() {
      let selector = process.new_selector() |> process.select_other(grpc.event)
      let answer = case grpc.start(channel, path, message, timeout_ms) {
        Ok(_) ->
          grpc.collect(selector, monotonic_ms() + timeout_ms, state, fold)
          |> result.map_error(grpc_failure)
        Error(reason) -> Error(Unreachable(string.inspect(reason)))
      }
      process.send(reply, answer)
    })
  let monitor = process.monitor(caller)
  let answer =
    process.new_selector()
    |> process.select(reply)
    |> process.select_specific_monitor(monitor, fn(down) {
      Error(Unreachable(string.inspect(down)))
    })
    |> process.selector_receive(timeout_ms)
  process.demonitor_process(monitor)
  case answer {
    Ok(answer) -> answer
    Error(Nil) -> {
      process.kill(caller)
      Error(Timeout)
    }
  }
}

fn grpc_failure(end: grpc.End) -> Failure {
  case end {
    grpc.Expired -> Timeout
    grpc.Failed(status, message) -> Refused(status:, message:)
    grpc.NoStatus -> Unreachable("the stream ended without a status")
  }
}

/// Why there is no reply. After `HttpTimeout` or `HttpBroken` the server may
/// still have done the work.
pub type HttpFailure {
  HttpTimeout
  /// The certificate or the handshake was refused.
  HttpTls
  /// No connection.
  HttpUnreachable
  /// The connection broke or the reply was not HTTP.
  HttpBroken
}

/// Monotonic milliseconds. Only differences between readings are meaningful.
pub const monotonic_ms = clock.monotonic_ms

/// Milliseconds since the Unix epoch on the OS clock, including suspend.
pub const wall_ms = clock.wall_ms

/// Sets the receive buffer in bytes for connections accepted from now on.
pub const set_receive_buffer = application.set_receive_buffer

/// Shares a value between processes without copying it. It stays until VM exit.
pub const share = memory.share

/// Reclaims garbage of the calling process before it goes idle.
pub const collect_garbage = memory.collect_garbage

/// Why the memory of a process could not be read.
pub type MemoryFailure =
  memory.Failure

/// Bytes held by a running process, excluding large binaries.
pub const memory_of = memory.memory_of

/// Any status is a reply, with lower-case header names and a body.
pub type HttpReply =
  http_messages.Reply

/// Authorities that a request trusts beside the ones of the system.
pub type Authorities =
  authorities.Authorities

pub const trust = authorities.operations

/// One POST request with `httpc`, the client of Erlang. `gleam_httpc` wraps it
/// too, but cannot switch off its repeat after a `Retry-After` reply. The request
/// is sent once, follows no redirect and trusts the authorities of the system.
pub fn http_post(
  url url: String,
  headers headers: List(#(String, String)),
  content_type content_type: String,
  body body: BitArray,
  timeout_ms timeout_ms: Int,
) -> Result(HttpReply, HttpFailure) {
  http_request(HttpPost(content_type, body), url:, headers:, timeout_ms:)
}

/// Like `http_post`, but long polls never queue behind ordinary requests.
pub fn http_wait(
  url url: String,
  headers headers: List(#(String, String)),
  content_type content_type: String,
  body body: BitArray,
  timeout_ms timeout_ms: Int,
) -> Result(HttpReply, HttpFailure) {
  use _ <- result.try(http_messages.start() |> result.replace_error(HttpBroken))
  let text = charlist.from_string
  #(text(url), http_messages.request_headers(headers), text(content_type), body)
  |> http_messages.wait(timeout_ms)
  |> result.map_error(http_failure)
}

/// The methods of `http_request`. POST, PUT and PATCH carry the supplied body.
pub type HttpMethod {
  HttpGet
  HttpPost(content_type: String, body: BitArray)
  HttpPut(content_type: String, body: BitArray)
  HttpPatch(content_type: String, body: BitArray)
  HttpDelete
}

/// Like `http_post`, with every method.
pub fn http_request(
  method method: HttpMethod,
  url url: String,
  headers headers: List(#(String, String)),
  timeout_ms timeout_ms: Int,
) -> Result(HttpReply, HttpFailure) {
  http_trusting(authorities.system, method, url, headers, timeout_ms)
}

/// Like `http_request`, to a server whose certificate one of these may have signed.
pub fn http_trusting(
  trusted: Authorities,
  method: HttpMethod,
  url: String,
  headers: List(#(String, String)),
  timeout_ms: Int,
) -> Result(HttpReply, HttpFailure) {
  let text = charlist.from_string
  let ask = #(text(url), http_messages.request_headers(headers))
  let with = fn(kind, body) { #(ask.0, ask.1, text(kind), body) }
  case method {
    HttpGet -> authorities.send(trusted, "get", ask, timeout_ms)
    HttpDelete -> authorities.send(trusted, "delete", ask, timeout_ms)
    HttpPost(kind, body) ->
      authorities.send(trusted, "post", with(kind, body), timeout_ms)
    HttpPut(kind, body) ->
      authorities.send(trusted, "put", with(kind, body), timeout_ms)
    HttpPatch(kind, body) ->
      authorities.send(trusted, "patch", with(kind, body), timeout_ms)
  }
  |> result.map_error(http_failure)
}

/// A whole reply, or what the fold made of the body of one with status 200.
pub type HttpAnswer(state) {
  HttpWhole(HttpReply)
  HttpStreamed(state)
}

/// Like `http_post`, but on 200 `fold` gets headers and arbitrary body chunks.
/// Bytes arriving with headers may wait for the next chunk. Without a length,
/// the caller must check completeness: a disconnect looks like a normal end.
/// The process running `fold` is killed soon after timeout.
pub fn http_post_stream(
  url url: String,
  headers headers: List(#(String, String)),
  content_type content_type: String,
  body body: BitArray,
  timeout_ms timeout_ms: Int,
  from state: state,
  with fold: fn(state, List(#(String, String)), BitArray) -> state,
) -> Result(HttpAnswer(state), HttpFailure) {
  let text = charlist.from_string
  #(text(url), http_messages.request_headers(headers), text(content_type), body)
  |> http_stream("post", _, timeout_ms, state, fold)
}

/// Like `http_post_stream`, with a GET request.
pub fn http_get_stream(
  url url: String,
  headers headers: List(#(String, String)),
  timeout_ms timeout_ms: Int,
  from state: state,
  with fold: fn(state, List(#(String, String)), BitArray) -> state,
) -> Result(HttpAnswer(state), HttpFailure) {
  let text = charlist.from_string
  let request = #(text(url), http_messages.request_headers(headers))
  http_stream("get", request, timeout_ms, state, fold)
}

fn http_stream(
  method: String,
  request: request,
  timeout_ms: Int,
  state: state,
  fold: fn(state, List(#(String, String)), BitArray) -> state,
) -> Result(HttpAnswer(state), HttpFailure) {
  use _ <- result.try(http_messages.start() |> result.replace_error(HttpBroken))
  let method = atom.create(method)
  case http_messages.stream(method, request, timeout_ms, state, fold) {
    Ok(http_messages.Unfolded(reply)) -> Ok(HttpWhole(reply))
    Ok(http_messages.Folded(state)) -> Ok(HttpStreamed(state))
    Error(failure) -> Error(http_failure(failure))
  }
}

fn http_failure(failure: http_messages.Failure) -> HttpFailure {
  case failure {
    http_messages.TimedOut -> HttpTimeout
    http_messages.TlsRefused -> HttpTls
    http_messages.NotConnected -> HttpUnreachable
    http_messages.Broken -> HttpBroken
  }
}

/// Standard input and output as a protocol of JSON lines needs them.
pub fn ready_stdio_for_protocol() -> Nil {
  stdio.ready_for_protocol()
}

/// Commands on another host over SSH, see `ffi/secure_shell`.
pub const ssh_transport = secure_shell.transport

/// The POSIX controlling terminal, independent of standard input and output.
pub type Terminal =
  terminal.Terminal

pub type TerminalFailure =
  terminal.Failure

pub const redirected_input = terminal.redirected_input

pub const open_terminal = terminal.open

pub const read_terminal_byte = terminal.read

pub const write_terminal = terminal.write

pub const read_secret = terminal.secret

/// Runs one executable, arguments intact, folding its stdout and stderr.
pub const run_executable = terminal.run

/// The worker that Oban calls for every job of ours.
pub const queue_worker = "Ffi.Queue.Worker"

/// Oban uses its own connection pool, separate from `storage`.
pub type QueueDatabase {
  QueueDatabase(
    host: String,
    port: Int,
    name: String,
    user: String,
    password: String,
    tls: QueueTls,
  )
}

/// Protection of the connection. `TlsUnverified` checks not who answers.
pub type QueueTls {
  TlsVerified
  TlsUnverified
  TlsOff
}

/// A dedicated Postgrex connection, linked to the caller. A disconnect ends it.
pub fn start_notifications(
  database: QueueDatabase,
  application_name: String,
) -> Result(process.Pid, NotificationFailure) {
  queue.start_notifications(database, application_name)
}

pub type NotificationFailure =
  queue.NotificationFailure

/// Subscribes the caller and returns the reference carried by each message.
pub const listen = queue.listen

pub type Notification =
  queue.Notification

pub const notification = queue.Notification

/// Selects messages sent by Postgrex to the caller of `listen`.
pub const notifications = queue.notifications

/// `pause` gives the seconds to wait after an attempt with this number.
pub type QueuePlan {
  QueuePlan(
    application_name: String,
    connections: Int,
    rescue_after_ms: Int,
    rescue_every_ms: Int,
    look_every_ms: Int,
    pause: fn(Int) -> Int,
  )
}

/// One kind of job, one at a time on each node. `remaining_ms` gets the
/// milliseconds since the attempt began and gives what is left; at 0 the job
/// does not run and the attempt fails.
pub type Queue {
  Queue(
    name: String,
    remaining_ms: fn(Int) -> Int,
    run: fn(QueueJob) -> QueueAnswer,
  )
}

/// One attempt at a job. `attempt` counts from 1 up to `attempts`.
pub type QueueJob {
  QueueJob(key: String, payload: String, attempt: Int, attempts: Int)
}

/// `Repeat` runs the job again while attempts are left, `Stop` never.
pub type QueueAnswer {
  Completed
  Repeat(reason: String)
  Stop(reason: String)
}

/// Why Oban did not start.
pub type QueueStartFailure =
  queue.StartFailure

/// The reason alone, without the name of the instance.
pub const queue_start_failure_to_string = queue.start_failure_to_string

/// Starts one instance of Oban on the schema `jobs`, linked to the caller. All
/// nodes give it the same name, and one VM gives each instance its own. Every
/// name becomes an atom, so names never come from users.
pub fn start_queues(
  instance: String,
  database: QueueDatabase,
  plan: QueuePlan,
  queues: List(Queue),
) -> Result(process.Pid, QueueStartFailure) {
  queue.start(instance, database, plan, queues)
}

/// The version of its tables that this Oban expects, whatever the database has.
pub const queue_schema_version = queue.schema_version

/// The first IPv4 address of a host, as this computer resolves its name.
pub const ipv4 = address.ipv4

pub const addresses = address.all

/// Why `download` has no answer.
pub type DownloadFailure {
  DownloadTooLarge
  DownloadFailed
}

/// A bounded GET to a checked address, see `ffi/download`.
pub fn download(
  url url: String,
  host host: String,
  limit limit: Int,
  timeout_ms timeout_ms: Int,
) -> Result(#(Int, BitArray), DownloadFailure) {
  let reply = download.get(url:, host:, limit:, timeout_ms:)
  use failure <- result.map_error(reply)
  case failure {
    download.PastLimit -> DownloadTooLarge
    download.NoAnswer -> DownloadFailed
  }
}

/// One keyed HTTPS request to a checked address, see `ffi/keyed_get`.
pub const keyed_request = keyed_get.authorised

pub type KeyedFailure =
  keyed_get.Failure

/// Why `inflate` has no bytes.
pub type InflateFailure {
  InflateTooLarge
  /// The stream is broken or cut off.
  InflateCorrupt
}

/// A bounded `zlib` inflate, see `ffi/inflate`.
pub fn inflate(
  bytes: BitArray,
  gzip gzip: Bool,
  limit limit: Int,
) -> Result(BitArray, InflateFailure) {
  use failure <- result.map_error(inflate.inflate(bytes, gzip:, limit:))
  case failure {
    inflate.PastLimit -> InflateTooLarge
    inflate.Corrupt -> InflateCorrupt
  }
}

/// The next time a cron expression names, in seconds since 1970 of a wall clock.
pub const cron_next_after = cron.next_after
