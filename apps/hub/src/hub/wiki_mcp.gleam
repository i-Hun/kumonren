//// Read-only wiki calls use the team's catalog, not a turn or its autonomy.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import hub/autonomy
import hub/context.{type Context, type McpTools}
import mcp_hub
import wiki_sources.{type Batch, type Change, type Job, type Page}
import wisp

/// No credential, source or reply detail goes to the reader or the scheduler.
pub type Refusal {
  Unavailable
}

const changes_tool = "wiki_changes"

const access_tool = "wiki_access"

const protocol = "2026-07-28"

type Source {
  Source(tools: McpTools, tool: mcp_hub.Tool, place: String)
}

fn source(
  context: Context,
  scope: String,
  server: String,
) -> Result(Source, Refusal) {
  use tools <- result.try(option.to_result(context.mcp, Unavailable))
  use <- bool.guard(
    !string.starts_with(scope, "team/") || !mcp_hub.valid_server_name(server),
    Error(Unavailable),
  )
  // Keep the offered tools and audience, but never relax an approval, even
  // when the installation lets an agent run with full autonomy.
  let strict = autonomy.catalog(context.database, autonomy.Read)
  let catalog =
    mcp_hub.asking(tools.catalog, fn() {
      strict.modes() |> result.replace_error(mcp_hub.modes_unread)
    })
  use tool <- result.try(
    mcp_hub.describe_tool(
      catalog,
      [scope, "company"],
      server <> "/" <> changes_tool,
    )
    |> result.replace_error(Unavailable),
  )
  // Check both modes in the same published version.
  let access =
    list.any(tool.about.tools, fn(other) {
      other.name == access_tool && other.mode == mcp_hub.allow
    })
  use <- bool.guard(!access || tool.mode != mcp_hub.allow, Error(Unavailable))
  let place = crypto.hash(crypto.Sha256, bit_array.from_string(tool.place))
  Ok(Source(tools:, tool:, place: bit_array.base16_encode(place)))
}

fn credential(
  source: Source,
  person: String,
) -> Result(#(String, String), Refusal) {
  let tool = source.tool
  mcp_hub.personal_header(source.tools.keys, tool.server, tool.about, person)
  |> result.replace_error(Unavailable)
}

/// Bind the connection to this place and verify the collector's own key.
pub fn available(
  context: Context,
  scope: String,
  server: String,
  person: String,
) -> Result(String, Refusal) {
  use source <- result.try(source(context, scope, server))
  use _ <- result.map(credential(source, person))
  source.place
}

/// An incremental read uses only the connection of the person who set it up.
pub fn changes(context: Context, job: Job) -> Result(Batch, Refusal) {
  use source <- result.try(source(context, job.scope, job.server))
  use <- bool.guard(source.place != job.place, Error(Unavailable))
  let arguments =
    json.object([
      #("kind", json.string(job.kind)),
      #("cursor", json.string(job.cursor)),
      #("limit", json.int(50)),
    ])
  call(source, job.owner, changes_tool, arguments, 5000, 4_000_000, batch())
}

fn batch() -> Decoder(Batch) {
  use cursor <- decode.field("cursor", decode.string)
  use changes <- decode.field("changes", decode.list(change()))
  decode.success(wiki_sources.Batch(cursor:, changes:))
}

fn change() -> Decoder(Change) {
  use item <- decode.field("item", decode.string)
  use op <- decode.field("op", decode.string)
  case op {
    "remove" -> decode.success(wiki_sources.Remove(item))
    "put" -> {
      use version <- decode.field("version", decode.string)
      use title <- decode.field("title", decode.string)
      use body <- decode.field("body", decode.string)
      use url <- decode.field("url", decode.string)
      decode.success(wiki_sources.Put(item:, version:, title:, body:, url:))
    }
    _ -> decode.failure(wiki_sources.Remove(item), "put or remove")
  }
}

/// Never send projected content or the collector's key to check a reader.
pub fn allowed(context: Context, person: String, page: Page) -> Bool {
  case source(context, page.scope, page.server) {
    Error(Unavailable) -> False
    Ok(source) if source.place != page.place -> False
    Ok(source) -> {
      let arguments =
        json.object([
          #("kind", json.string(page.kind)),
          #("reader", json.string(person)),
          #("item", json.string(page.item)),
          #("version", json.string(page.version)),
        ])
      let grant = {
        use reader <- decode.field("reader", decode.string)
        use item <- decode.field("item", decode.string)
        use version <- decode.field("version", decode.string)
        use allowed <- decode.field("allowed", decode.bool)
        decode.success(
          allowed
          && reader == person
          && item == page.item
          && version == page.version,
        )
      }
      call(source, person, access_tool, arguments, 1000, 16_384, grant)
      == Ok(True)
    }
  }
}

fn call(
  source: Source,
  person: String,
  name: String,
  arguments: Json,
  timeout_ms: Int,
  limit: Int,
  decoder: Decoder(a),
) -> Result(a, Refusal) {
  use key <- result.try(
    mcp_hub.key_for_call(source.tools.keys, source.tool, person:)
    |> result.replace_error(Unavailable),
  )
  use header <- result.try(option.to_result(key.own, Unavailable))
  let headers = [
    header,
    #("accept", "application/json, text/event-stream"),
    #("connection", "close"),
    #("mcp-protocol-version", protocol),
    #("mcp-method", "tools/call"),
    #("mcp-name", name),
  ]
  // httpc never follows a redirect. Fold only a successful response, retaining
  // no more than the limit, even when the length was not announced.
  use response <- result.try(
    ffi.http_post_stream(
      url: source.tool.about.url,
      headers:,
      content_type: "application/json",
      body: request(name, arguments),
      timeout_ms: int.min(timeout_ms, source.tools.timeout_ms),
      from: Ok(<<>>),
      with: fn(state, headers, bytes) { take(state, headers, bytes, limit) },
    )
    |> result.replace_error(Unavailable),
  )
  case response {
    // The next read renews a refused key, where it can be. This one is over.
    ffi.HttpWhole(#(401, _, _)) -> {
      case key.refused() {
        Ok(Nil) -> Nil
        Error(_) -> wisp.log_error("wiki: a refused key was not marked old")
      }
      Error(Unavailable)
    }
    ffi.HttpWhole(_) | ffi.HttpStreamed(Error(Unavailable)) ->
      Error(Unavailable)
    ffi.HttpStreamed(Ok(bytes)) ->
      json.parse_bits(bytes, reply(decoder))
      |> result.replace_error(Unavailable)
  }
}

fn request(name: String, arguments: Json) -> BitArray {
  let meta =
    json.object([
      #("io.modelcontextprotocol/protocolVersion", json.string(protocol)),
      #("io.modelcontextprotocol/clientCapabilities", json.object([])),
      #(
        "io.modelcontextprotocol/clientInfo",
        json.object([
          #("name", json.string("kumonren")),
          #("version", json.string("1")),
        ]),
      ),
    ])
  let params =
    json.object([
      #("name", json.string(name)),
      #("arguments", arguments),
      #("_meta", meta),
    ])
  json.object([
    #("jsonrpc", json.string("2.0")),
    #("id", json.int(1)),
    #("method", json.string("tools/call")),
    #("params", params),
  ])
  |> json.to_string
  |> bit_array.from_string
}

fn take(
  state: Result(BitArray, Refusal),
  headers: List(#(String, String)),
  bytes: BitArray,
  limit: Int,
) -> Result(BitArray, Refusal) {
  use body <- result.try(state)
  use <- bool.guard(
    bit_array.byte_size(body) + bit_array.byte_size(bytes) > limit,
    Error(Unavailable),
  )
  use <- bool.guard(body == <<>> && !complete_json(headers), Error(Unavailable))
  Ok(<<body:bits, bytes:bits>>)
}

fn complete_json(headers: List(#(String, String))) -> Bool {
  let content = list.key_find(headers, "content-type")
  let partial = list.key_find(headers, "content-range")
  case content, partial {
    Ok(content), Error(Nil) ->
      case string.split(string.lowercase(content), ";") {
        ["application/json", ..] -> True
        _ -> False
      }
    _, _ -> False
  }
}

/// A plausible success inside an error reply grants nothing.
fn reply(payload: Decoder(a)) -> Decoder(a) {
  let data = {
    use failed <- decode.field("isError", decode.bool)
    use content <- decode.field("structuredContent", without_error(payload))
    case failed {
      True -> decode.failure(content, "successful tool result")
      False -> decode.success(content)
    }
  }
  use rpc <- decode.field("jsonrpc", decode.string)
  use id <- decode.field("id", decode.int)
  use value <- decode.field("result", without_error(data))
  case rpc, id {
    "2.0", 1 -> without_error(decode.success(value))
    _, _ -> decode.failure(value, "matching JSON-RPC response")
  }
}

fn without_error(decoder: Decoder(a)) -> Decoder(a) {
  use error <- decode.optional_field("error", False, decode.success(True))
  use value <- decode.then(decoder)
  case error {
    True -> decode.failure(value, "no error")
    False -> decode.success(value)
  }
}
