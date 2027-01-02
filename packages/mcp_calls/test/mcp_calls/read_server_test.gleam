//// The tools of a server, read from what servers of both revisions answer.

import ffi
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import mcp_calls
import mcp_calls/ports.{type Answer, type Ask}
import mcp_calls/read_server/handler
import mcp_calls/read_server/offer

/// What a request asked for: its method and its cursor.
fn asked(body: String) -> #(String, String) {
  let assert Ok(asked) =
    json.parse(body, {
      use method <- decode.field("method", decode.string)
      use cursor <- decode.then(decode.optionally_at(
        ["params", "cursor"],
        "",
        decode.string,
      ))
      decode.success(#(method, cursor))
    })
  asked
}

fn result(text: String) -> Result(Answer, ports.AskFailure) {
  let body = "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":" <> text <> "}"
  Ok(#(200, [#("content-type", "application/json")], body))
}

fn tool(name: String) -> String {
  "{\"name\":\"" <> name <> "\",\"inputSchema\":{\"type\":\"object\"}}"
}

fn read(ask: Ask) -> Result(String, handler.Refusal) {
  use #(protocol, offers) <- result.map(handler.handle(ask))
  offer.write("https://crm.test/mcp", protocol, None, offers)
}

/// What the person is told when there is no list.
fn problem(ask: Ask) -> String {
  let assert Error(refusal) = read(ask)
  handler.refusal_to_string(refusal)
}

pub fn a_newer_server_is_read_page_by_page_test() -> Nil {
  let ask = fn(headers, body) {
    assert list.key_find(headers, "mcp-protocol-version") == Ok("2026-07-28")
    assert string.contains(body, "io.modelcontextprotocol/protocolVersion")
    case asked(body) {
      #("tools/list", "") ->
        result(
          "{\"resultType\":\"complete\",\"nextCursor\":\"p2\",\"tools\":["
          <> tool("find")
          <> "]}",
        )
      #("tools/list", "p2") ->
        result(
          "{\"resultType\":\"complete\",\"tools\":[" <> tool("drop") <> "]}",
        )
      _ -> Error(ports.AnswerNotText)
    }
  }
  let assert Ok(text) = read(ask)
  let line = fn(name) {
    "{\"name\":\""
    <> name
    <> "\",\"mode\":\"ask\",\"description\":\""
    <> name
    <> "\",\"input_schema\":{\"type\":\"object\"},\"output_schema\":{\"type\":\"string\"}}"
  }
  assert text
    == "{\"url\":\"https://crm.test/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"Tools of https://crm.test/mcp\",\"tools\":[\n"
    <> line("find")
    <> ",\n"
    <> line("drop")
    <> "\n]}"
}

pub fn discovery_omits_unknown_output_schema_metadata_and_the_operator_setting_test() -> Nil {
  let assert Ok(text) =
    read(fn(_, _) {
      result(
        "{\"resultType\":\"complete\",\"tools\":[{\"name\":\"find\",\"inputSchema\":{},\"outputSchema\":{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"integer\"}},\"diagnosticHint\":\"A short message\"}}]}",
      )
    })
  assert string.contains(text, "\"output_schema\":{\"type\":\"string\"}")
  assert !string.contains(text, "diagnosticHint")
  assert !string.contains(text, "show_error_text")
}

pub fn an_older_server_is_greeted_and_keeps_its_session_test() -> Nil {
  let ask = fn(headers, body) {
    let session = list.key_find(headers, "mcp-session-id")
    case asked(body).0, session {
      "initialize", Error(Nil) ->
        Ok(#(
          200,
          [#("mcp-session-id", "s1")],
          // Many servers answer with a stream of events.
          "event: message\r\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"protocolVersion\":\"2025-06-18\"}}\r\n\r\n",
        ))
      "notifications/initialized", Ok("s1") -> Ok(#(202, [], ""))
      "tools/list", Ok("s1") -> {
        assert list.key_find(headers, "mcp-protocol-version")
          == Ok("2025-06-18")
        result("{\"tools\":[" <> tool("find") <> "]}")
      }
      _, _ -> Ok(#(400, [], "Bad Request: no session"))
    }
  }
  let assert Ok(text) = read(ask)
  assert string.contains(text, "\"protocol\":\"2025-11-25\"")
  assert string.contains(text, "\"name\":\"find\"")
}

/// One tool with these fields too.
fn described(more: String) -> String {
  named("find", more)
}

fn named(name: String, more: String) -> String {
  let ask = fn(_, _) {
    result(
      "{\"resultType\":\"complete\",\"nextCursor\":\"\",\"tools\":[{\"name\":\""
      <> name
      <> "\",\"inputSchema\":{}"
      <> more
      <> "}]}",
    )
  }
  let assert Ok(text) = read(ask)
  text
}

pub fn a_tool_without_a_description_has_its_title_test() -> Nil {
  let text = described(",\"title\":\"Find it\",\"description\":\"\"")
  assert string.contains(text, "\"description\":\"Find it\"")
}

/// Only a server that says so itself, and nothing else, gets a tool that asks
/// nobody. One that it calls destructive is asked about alone.
pub fn a_tool_that_only_reads_asks_nobody_test() -> Nil {
  use #(hints, mode) <- list.each([
    #("{\"readOnlyHint\":true}", "allow"),
    #("{\"readOnlyHint\":false}", "ask"),
    #("{\"readOnlyHint\":true,\"destructiveHint\":true}", "ask_alone"),
    #("{\"destructiveHint\":true}", "ask_alone"),
    #("{\"destructiveHint\":false}", "ask"),
    #("{\"readOnlyHint\":null}", "ask"),
    #("{}", "ask"),
    #("null", "ask"),
  ])
  let text = described(",\"annotations\":" <> hints)
  assert string.contains(text, "\"mode\":\"" <> mode <> "\"")
}

/// Only a schema that is obeyed to the letter is taken over, and the person is
/// told of another one.
pub fn a_schema_that_nobody_obeys_is_named_test() -> Nil {
  let id =
    "{\"properties\":{\"id\":{\"type\":\"integer\"}},\"type\":\"object\"}"
  let text = described(",\"outputSchema\":" <> id)
  assert string.contains(text, "\"output_schema\":" <> id)
  assert !string.contains(text, "remark")
  let text =
    described(",\"outputSchema\":{\"type\":\"string\",\"pattern\":\"a\"}")
  assert string.contains(text, "\"output_schema\":{\"type\":\"string\"}")
  assert string.contains(text, "\"remark\":")
}

pub fn what_is_wrong_is_said_test() -> Nil {
  assert problem(fn(_, _) { Error(ports.Unreachable) })
    == "no connection to the server"
  assert problem(fn(_, _) { Ok(#(401, [], "who are you, SECRET?")) })
    == "the server wants a key, or another one: status 401"
  assert problem(fn(_, _) { Ok(#(200, [], "<html>SECRET</html>")) })
    == "as 2026-07-28: the answer to tools/list is not what MCP asks for: status 200; as 2025-11-25: the answer to initialize is not what MCP asks for: status 200"
}

/// The address is in the text that is published, and a line break in a key would
/// add a header. Nobody is asked.
pub fn a_key_in_a_wrong_place_is_refused_test() -> Nil {
  use #(url, key) <- list.each([
    #("https://crm.test/mcp?key=SECRET", []),
    #("https://me:SECRET@crm.test/mcp", []),
    #("https://crm.test/mcp", [#("x-key", "SECRET\nx-other: 1")]),
  ])
  let assert Error(refusal) =
    mcp_calls.read_server(
      url:,
      key:,
      sign_in: None,
      authorities: ffi.trust.system,
    )
  let problem = mcp_calls.server_not_read_to_string(refusal)
  assert string.contains(problem, "key")
  assert !string.contains(problem, "SECRET")
}

pub fn a_list_without_an_end_is_left_test() -> Nil {
  let ask = fn(_, body) {
    case asked(body).0 {
      "tools/list" -> result("{\"tools\":[],\"nextCursor\":\"again\"}")
      _ -> result("{\"protocolVersion\":\"2025-11-25\"}")
    }
  }
  assert problem(ask) == "the list of tools has no end"
}

/// A call of the newer revision without the header would be refused.
pub fn a_server_that_wants_arguments_in_headers_is_read_as_older_test() -> Nil {
  let owner =
    "{\"name\":\"find\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"owner\":{\"type\":\"string\",\"x-mcp-header\":\"owner\"}}}}"
  let ask = fn(headers, body) {
    case asked(body).0, list.key_find(headers, "mcp-protocol-version") {
      "tools/list", Ok("2026-07-28") ->
        result("{\"resultType\":\"complete\",\"tools\":[" <> owner <> "]}")
      "initialize", _ -> result("{\"protocolVersion\":\"2025-11-25\"}")
      "notifications/initialized", _ -> Ok(#(202, [], ""))
      "tools/list", _ -> result("{\"tools\":[" <> owner <> "]}")
      _, _ -> Error(ports.AnswerNotText)
    }
  }
  let assert Ok(text) = read(ask)
  assert string.contains(text, "\"protocol\":\"2025-11-25\"")
}

/// A server that says nothing of a tool whose name says that it destroys does
/// not get it run as a change that can be undone.
pub fn a_tool_without_hints_that_deletes_by_its_name_is_asked_alone_test() -> Nil {
  use #(name, hints, mode) <- list.each([
    #("delete_repository", "{}", "ask_alone"),
    #("repositoryRemove", "null", "ask_alone"),
    #("cache.purge-all", "{\"readOnlyHint\":false}", "ask_alone"),
    #("DeletePage", "{}", "ask_alone"),
    #("XMLRemove", "{}", "ask_alone"),
    #("HTTPDelete", "{}", "ask_alone"),
    #("APIDelete", "{}", "ask_alone"),
    #("DELETEPage", "{}", "ask_alone"),
    #("repo:delete", "{}", "ask_alone"),
    #("delete2", "{}", "ask_alone"),
    #("DELETE_PAGE", "{}", "ask_alone"),
    #("delete", "{}", "ask_alone"),
    #("pageDelete", "{}", "ask_alone"),
    // Another word, or another form of one.
    #("undelete_page", "{}", "ask"),
    #("wiper_settings", "{}", "ask"),
    #("removal_policy", "{}", "ask"),
    #("list_deleted", "{}", "ask"),
    #("HTTPDeleted", "{}", "ask"),
    #("DELETED_items", "{}", "ask"),
    // The server says otherwise.
    #("delete_cache", "{\"readOnlyHint\":true}", "allow"),
    #("delete_draft", "{\"destructiveHint\":false}", "ask"),
    #("list_deleted", "{\"readOnlyHint\":true}", "allow"),
    #("dropdown_options", "{}", "ask"),
    #("add_comment", "{}", "ask"),
  ])
  let text = named(name, ",\"annotations\":" <> hints)
  assert string.contains(text, "\"mode\":\"" <> mode <> "\"")
}
