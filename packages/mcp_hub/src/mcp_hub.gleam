//// Public entry of the mcp_hub module. Other packages import only this file.
////
//// Documents are the files of a report product. A document never changes, and
//// only the white-listed fields of a report can leave this module.
////
//// Calls of MCP servers go through agentgateway, which asks this module about
//// each one (ADR-0006).

import gleam/list
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import mcp_hub/add_document/handler as add
import mcp_hub/add_document/postgres as add_postgres
import mcp_hub/decide_call/ext_mcp
import mcp_hub/domain
import mcp_hub/gateway_config
import mcp_hub/ports
import mcp_hub/read_document/handler as read
import mcp_hub/read_document/postgres as read_postgres
import mcp_hub/verify_citations/handler as verify
import mcp_hub/verify_citations/postgres as verify_postgres
import pog

pub type DocumentStore =
  ports.DocumentStore

pub type Added {
  Added(sha256: String)
  AlreadyThere(sha256: String)
}

pub type Document {
  Document(name: String, sha256: String, content: String)
}

pub type Citation {
  Citation(document: String, pointer: String, value: Int)
}

pub type Refusal {
  InvalidName
  InvalidReport
  /// The name already holds another body. A document never changes.
  NameTaken
  /// Not the read tool, or the turn was not granted it.
  ToolDenied
  InvalidTurnId
  /// No such document. Its name is not a document name, or it is not there.
  UnknownDocument
  /// Zero-based index of the first bad citation, without the text of the model.
  InvalidCitation(index: Int)
  TryAgain
  Failed(detail: String)
}

pub const read_tool = domain.read_tool

pub fn postgres(db: pog.Connection) -> DocumentStore {
  ports.DocumentStore(
    add: fn(name, sha256, body) { add_postgres.add(db, name, sha256, body) },
    read: fn(name, turn_id) { read_postgres.read(db, name, turn_id) },
    documents_read_by: fn(turn_id) {
      verify_postgres.documents_read_by(db, turn_id)
    },
  )
}

/// Stores an immutable document under a name. Called by the operator's
/// configuration, never by a model.
pub fn add_document(
  store: DocumentStore,
  name name: String,
  body body: String,
) -> Result(Added, Refusal) {
  case add.handle(store, add.Command(name:, body:)) {
    Ok(domain.Added(sha256:)) -> Ok(Added(sha256))
    Ok(domain.AlreadyThere(sha256:)) -> Ok(AlreadyThere(sha256))
    Error(add.InvalidName) -> Error(InvalidName)
    Error(add.InvalidReport) -> Error(InvalidReport)
    Error(add.NameTaken) -> Error(NameTaken)
    Error(add.TryAgain) -> Error(TryAgain)
    Error(add.Failed(detail:)) -> Error(Failed(detail:))
  }
}

/// Reads one document for a turn. The turn id came from a verified token, so
/// it is trusted here.
pub fn read_document(
  store: DocumentStore,
  turn_id turn_id: String,
  granted_tools granted_tools: List(String),
  tool tool: String,
  document document: String,
) -> Result(Document, Refusal) {
  case
    read.handle(store, read.Command(turn_id:, granted_tools:, tool:, document:))
  {
    Ok(read.Document(name:, sha256:, content:)) ->
      Ok(Document(name:, sha256:, content:))
    Error(read.ToolDenied) -> Error(ToolDenied)
    Error(read.InvalidTurnId) -> Error(InvalidTurnId)
    Error(read.UnknownDocument) -> Error(UnknownDocument)
    Error(read.TryAgain) -> Error(TryAgain)
    Error(read.Failed(detail:)) -> Error(Failed(detail:))
  }
}

/// An empty list is `Ok`: two equal reports have no differences. The caller
/// extracts the citations from the answer and decides whether it may have none.
pub fn verify_citations(
  store: DocumentStore,
  turn_id turn_id: String,
  citations citations: List(Citation),
) -> Result(Nil, Refusal) {
  let commands =
    list.map(citations, fn(citation) {
      verify.Citation(
        document: citation.document,
        pointer: citation.pointer,
        value: citation.value,
      )
    })
  case verify.handle(store, verify.Command(turn_id:, citations: commands)) {
    Ok(Nil) -> Ok(Nil)
    Error(verify.InvalidTurnId) -> Error(InvalidTurnId)
    Error(verify.InvalidCitation(index:)) -> Error(InvalidCitation(index))
    Error(verify.TryAgain) -> Error(TryAgain)
    Error(verify.Failed(detail:)) -> Error(Failed(detail:))
  }
}

/// Why a call is not sent.
pub type CallRefusal {
  /// The token is not one of ours, or too old.
  NotSignedIn
  /// The turn of the token has ended, or another engine holds it.
  TurnOver
  /// Not in the catalog, or not for this person. The two look the same.
  UnknownTool
  /// Nobody could tell now.
  Undecided
  Broken(detail: String)
}

/// Where the hub listens for the gateway, and three PEM files: the authority
/// that signs certificates of gateways and of nobody else, our certificate and
/// its key.
pub type DecisionChannel {
  DecisionChannel(
    bind: String,
    port: Int,
    authority: String,
    certificate: String,
    key: String,
  )
}

/// Answers the gateway about each call: `caller` reads its token, `may_call`
/// gets the server and the tool. Without this channel the gateway sends
/// nothing. `report` gets the details that a client must not see.
pub fn decision_channel(
  channel: DecisionChannel,
  caller caller: fn(String) -> Result(caller, CallRefusal),
  may_call may_call: fn(caller, String, String) -> Result(Nil, CallRefusal),
  report report: fn(String) -> Nil,
) -> ChildSpecification(Nil) {
  let DecisionChannel(bind:, port:, authority:, certificate:, key:) = channel
  let calls =
    ports.Calls(
      caller: fn(token) { caller(token) |> result.map_error(call_error) },
      may_call: fn(caller, server, tool) {
        may_call(caller, server, tool) |> result.map_error(call_error)
      },
    )
  use <- supervision.supervisor
  ext_mcp.Channel(bind:, port:, authority:, certificate:, key:)
  |> ext_mcp.start(calls, report)
  |> result.map(fn(pid) { actor.Started(pid:, data: Nil) })
  |> result.map_error(actor.InitFailed)
}

fn call_error(refusal: CallRefusal) -> ports.CallError {
  case refusal {
    NotSignedIn -> ports.NotSignedIn
    TurnOver -> ports.TurnOver
    UnknownTool -> ports.UnknownTool
    Undecided -> ports.CallUndecided
    Broken(detail:) -> ports.CallDefect(detail:)
  }
}

/// The configuration file of agentgateway, or the name of a server that it would
/// not take: a name has up to 63 lowercase letters, digits and inner hyphens and
/// stands once. `servers` are names and addresses. `hub` is the `host:port` of the decision channel
/// and `hub_name` the name in its certificate. The three files are those of
/// the gateway. `public_keys` is the key set of turn tokens.
pub fn gateway_config(
  port port: Int,
  hub hub: String,
  hub_name hub_name: String,
  authority authority: String,
  certificate certificate: String,
  key key: String,
  public_keys public_keys: String,
  issuer issuer: String,
  audience audience: String,
  servers servers: List(#(String, String)),
) -> Result(String, String) {
  gateway_config.render(gateway_config.Settings(
    port:,
    hub:,
    hub_name:,
    authority:,
    certificate:,
    key:,
    public_keys:,
    issuer:,
    audience:,
    servers: list.map(servers, fn(server) {
      gateway_config.Server(name: server.0, url: server.1)
    }),
  ))
}
