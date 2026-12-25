import airflow_mcp/airflow.{type Version, Three, Two}
import airflow_mcp/session
import airflow_mcp/support.{type Asked, Asked}
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// What Airflow was asked, and the text and `isError` for the agent.
fn call(
  version: Version,
  tool: String,
  arguments: List(#(String, Json)),
  answer: #(Int, String),
) -> #(Option(Asked), String, Bool) {
  let asked = process.new_subject()
  let context =
    support.context(version, asked, fn(_, url) {
      // The person is still signed in, whatever the answer is.
      case string.ends_with(url, "/dags?limit=1") {
        True -> #(200, "{}")
        False -> answer
      }
    })
  let assert Some(key) =
    session.seal(context.sealer, session.Access, [#("_token", "ada")], 2000)
  let assert #(200, body) =
    support.mcp(context, Some(key), "tools/call", [
      #("name", json.string(tool)),
      #("arguments", json.object(arguments)),
    ])
  let assert Ok(#([text], is_error)) =
    json.parse(body, {
      use texts <- decode.subfield(
        ["result", "content"],
        decode.list(decode.at(["text"], decode.string)),
      )
      use is_error <- decode.subfield(["result", "isError"], decode.bool)
      decode.success(#(texts, is_error))
    })
  #(process.receive(asked, 0) |> option.from_result, text, is_error)
}

const site = "http://airflow:8080"

pub fn both_versions_start_a_run_test() -> Nil {
  let arguments = [
    #("dag_id", json.string("daily/x")),
    #("conf", json.object([#("day", json.array([1, 2], json.int))])),
    #("note", json.string("asked by Ada")),
  ]
  let answer = #(200, "{\"dag_run_id\":\"r1\",\"state\":\"queued\",\"dag\":1}")
  let assert #(asked, text, False) = call(Two, "start_run", arguments, answer)
  assert text == "{\"dag_run_id\":\"r1\",\"state\":\"queued\"}"
  assert asked
    == Some(Asked(
      "post",
      site <> "/api/v1/dags/daily%2Fx/dagRuns",
      "_token=ada",
      "{\"conf\":{\"day\":[1,2]},\"note\":\"asked by Ada\"}",
    ))
  let assert #(asked, _, False) = call(Three, "start_run", arguments, answer)
  assert asked
    == Some(Asked(
      "post",
      site <> "/api/v2/dags/daily%2Fx/dagRuns",
      "_token=ada",
      "{\"conf\":{\"day\":[1,2]},\"note\":\"asked by Ada\",\"logical_date\":null}",
    ))
}

pub fn a_list_shows_what_matters_test() -> Nil {
  let answer = #(
    200,
    "{\"dags\":[{\"dag_id\":\"a\",\"file_token\":\"x\",\"tags\":[{\"name\":\"t\"}],\"description\":null}],\"total_entries\":3}",
  )
  let assert #(asked, text, False) =
    call(Three, "list_dags", [#("search", json.string("a"))], answer)
  let assert Some(Asked("get", url, _, "")) = asked
  assert url == site <> "/api/v2/dags?dag_id_pattern=%25a%25&limit=25&offset=0"
  assert text
    == "{\"dags\":[{\"dag_id\":\"a\",\"tags\":[{\"name\":\"t\"}]}],\"total\":3}"
}

pub fn tasks_are_repeated_by_name_or_after_a_failure_test() -> Nil {
  let run = [#("dag_id", json.string("a")), #("run_id", json.string("r"))]
  let body = fn(arguments) {
    let assert #(Some(Asked("post", _, _, body)), _, False) =
      call(Two, "repeat_tasks", arguments, #(200, "{\"task_instances\":[]}"))
    body
  }
  assert body(run)
    == "{\"dry_run\":false,\"dag_run_id\":\"r\",\"only_failed\":true,\"include_downstream\":false,\"reset_dag_runs\":true}"
  let named = #("task_ids", json.array(["t"], json.string))
  assert string.contains(body([named, ..run]), "\"only_failed\":false")
}

pub fn a_dag_is_paused_test() -> Nil {
  let assert #(asked, _, False) =
    call(
      Two,
      "pause_dag",
      [#("dag_id", json.string("a")), #("paused", json.bool(True))],
      #(200, "{\"dag_id\":\"a\",\"is_paused\":true}"),
    )
  assert asked
    == Some(Asked(
      "patch",
      site <> "/api/v1/dags/a?update_mask=is_paused",
      "_token=ada",
      "{\"is_paused\":true}",
    ))
}

pub fn a_log_is_text_and_keeps_its_end_test() -> Nil {
  let log = fn(version, answer) {
    let arguments = [
      #("dag_id", json.string("a")),
      #("run_id", json.string("r")),
      #("task_id", json.string("t")),
      #("try_number", json.int(1)),
    ]
    let assert #(_, text, False) =
      call(version, "read_log", arguments, #(200, answer))
    text
  }
  assert log(Two, "one\ntwo") == "one\ntwo"
  assert log(
      Three,
      "{\"content\":[{\"event\":\"one\",\"timestamp\":\"12:00\"},{\"event\":\"two\"}]}",
    )
    == "12:00 one\ntwo"
  assert log(Three, "{\"content\":[\"one\",\"two\"]}") == "one\ntwo"
  assert log(
      Three,
      "{\"content\":[{\"event\":\"Task failed\",\"error_detail\":[{\"exc_type\":\"ValueError\",\"exc_value\":\"no table\",\"frames\":[{\"filename\":\"a.py\",\"lineno\":3,\"name\":\"count\"}]}]}]}",
    )
    == "Task failed\n  a.py, line 3, in count\nValueError: no table"
  use letter <- list.each(["x", "ж", "€", "🦉"])
  let long = log(Two, string.repeat(letter, 30_000) <> "the reason")
  assert string.starts_with(long, "[the beginning is left out]\n" <> letter)
  assert string.ends_with(long, letter <> "the reason")
  // The hub cuts what is longer, at the end.
  assert bit_array.byte_size(<<long:utf8>>) <= 20_000
}

pub fn the_agent_hears_why_nothing_happened_test() -> Nil {
  let dag = [#("dag_id", json.string("a"))]
  let assert #(_, text, True) = call(Two, "start_run", dag, #(403, "{}"))
  assert text == "Airflow does not let this person do it."
  let assert #(_, text, True) = call(Two, "read_dag", dag, #(404, "no DAG a"))
  assert text == "Airflow refused it with status 404: no DAG a"
  let assert #(_, text, True) = call(Two, "start_run", dag, #(502, ""))
  assert string.contains(text, "may have happened")
  let assert #(_, text, True) =
    call(Two, "start_run", dag, #(200, "<html>Sign in</html>"))
  assert string.contains(text, "may have happened")
  let assert #(None, text, True) =
    call(Two, "read_dag", [#("dag_id", json.string(".."))], #(200, "{}"))
  assert string.contains(text, "only dots")
  let assert #(asked, text, True) = call(Two, "read_dag", [], #(200, "{}"))
  assert asked == None
  assert string.starts_with(text, "Wrong arguments. ")
}

pub fn everybody_may_read_what_the_tools_are_test() -> Nil {
  let context =
    support.context(Two, process.new_subject(), fn(_, _) { #(500, "") })
  let assert #(200, body) = support.mcp(context, None, "tools/list", [])
  let tool = {
    use name <- decode.field("name", decode.string)
    use reads <- decode.subfield(["annotations", "readOnlyHint"], decode.bool)
    decode.success(#(name, reads))
  }
  let assert Ok(tools) =
    json.parse(body, decode.at(["result", "tools"], decode.list(tool)))
  assert list.filter(tools, fn(tool) { !tool.1 })
    == [#("start_run", False), #("repeat_tasks", False), #("pause_dag", False)]
  let assert #(200, body) = support.mcp(context, None, "server/discover", [])
  assert string.contains(body, "[\"2026-07-28\"]")
  let assert #(200, body) = support.mcp(context, None, "prompts/list", [])
  assert string.contains(body, "\"id\":7")
  assert string.contains(body, "-32601")
}
