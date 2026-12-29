//// The GitHub MCP server's text results. Never use a title, body or comment
//// to find a change. A pin comes from the operator, not a file in the sandbox.

import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/string

pub type Problem {
  InvalidPin
  Refused
  Waiting
  Incomplete
  Mismatch
  Ambiguous
  Moved
  /// The task branch of a standing change has nothing to open yet.
  Unpublished
  /// GitHub did not answer a read before anything could open a pull request.
  Unanswered
  /// GitHub refused such a read with a status that a repeat cannot change.
  Rejected(status: Int)
  /// A read before that point failed, and nobody can tell why.
  Unopened
}

pub type Pin {
  Pin(
    owner: String,
    repo: String,
    id: Int,
    base: String,
    start: String,
    branch: String,
    head: String,
    pull: Int,
    workflows: List(Int),
  )
}

pub const branch_prefix = "task-"

pub fn task_key(task: String) -> String {
  crypto.hash(crypto.Sha256, <<task:utf8>>)
  |> bit_array.base16_encode
  |> string.slice(0, 32)
}

pub fn pin(task: String, operation: String) -> Result(Pin, Problem) {
  let decoder = {
    use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
    use owner <- decode.field("owner", decode.string)
    use repo <- decode.field("repo", decode.string)
    use id <- decode.field("repository_id", decode.int)
    use base <- decode.field("base", decode.string)
    use start <- decode.field("base_sha", decode.string)
    use head <- decode.field("head_sha", decode.string)
    use pull <- decode.field("pull", decode.int)
    use workflows <- decode.field("workflows", decode.list(decode.int))
    let branch = branch_prefix <> task_key(task)
    let pin = Pin(owner, repo, id, base, start, branch, head, pull, workflows)
    decode.success(#(dict.size(fields), pin))
  }
  use #(size, pin) <- result.try(
    json.parse(operation, decoder) |> result.replace_error(InvalidPin),
  )
  case
    size == 8
    && settings(pin.owner, pin.repo, pin.id, pin.base, pin.workflows)
    && pin.base != pin.branch
    && pin.pull >= 0
    && sha(pin.start)
    && sha(pin.head)
    && pin.head != pin.start
  {
    True -> Ok(pin)
    False -> Error(InvalidPin)
  }
}

/// What a pin and a standing change both have to hold.
pub fn settings(
  owner: String,
  repo: String,
  id: Int,
  base: String,
  workflows: List(Int),
) -> Bool {
  name(owner)
  && name(repo)
  && name(base)
  && id > 0
  && workflows != []
  && list.length(workflows) <= 32
  && list.unique(workflows) == workflows
  && list.all(workflows, fn(id) { id > 0 })
}

fn name(text: String) -> Bool {
  text != ""
  && string.code_unit_size(text) <= 100
  && !string.starts_with(text, ".")
  && !string.contains(text, "..")
  && list.all(string.to_graphemes(text), string.contains(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-",
    _,
  ))
}

pub fn sha(text: String) -> Bool {
  string.code_unit_size(text) == 40
  && text == string.lowercase(text)
  && result.is_ok(bit_array.base16_decode(text))
}

fn full(pin: Pin) -> String {
  pin.owner <> "/" <> pin.repo
}

pub fn url(pin: Pin) -> String {
  "https://github.com/" <> full(pin)
}

pub fn link(pin: Pin, number: Int) -> String {
  url(pin) <> "/pull/" <> int.to_string(number)
}

pub fn parse(text: String, decoder: Decoder(a)) -> Result(a, Problem) {
  json.parse(text, decoder) |> result.replace_error(Incomplete)
}

pub fn repository(pin: Pin, text: String) -> Result(Nil, Problem) {
  let item = {
    use id <- decode.field("id", decode.int)
    use name <- decode.field("full_name", decode.string)
    use private <- decode.field("private", decode.bool)
    use fork <- decode.field("fork", decode.bool)
    use archived <- decode.field("archived", decode.bool)
    decode.success(
      id == pin.id && name == full(pin) && !private && !fork && !archived,
    )
  }
  let decoder = {
    use total <- decode.field("total_count", decode.int)
    use incomplete <- decode.field("incomplete_results", decode.bool)
    use items <- decode.field("items", decode.list(item))
    decode.success(#(total, incomplete, items))
  }
  use found <- result.try(parse(text, decoder))
  case found {
    #(1, False, [True]) -> Ok(Nil)
    _ -> Error(Mismatch)
  }
}

fn side(repo: String, ref: String) -> Decoder(#(Bool, String)) {
  use name <- decode.field("repo", decode.at(["full_name"], decode.string))
  use branch <- decode.field("ref", decode.string)
  use sha <- decode.field("sha", decode.string)
  decode.success(#(name == repo && branch == ref, sha))
}

pub type Pull {
  Pull(number: Int, head: String)
}

fn details(pin: Pin) -> Decoder(Result(Pull, Problem)) {
  use number <- decode.field("number", decode.int)
  use state <- decode.field("state", decode.string)
  use address <- decode.field("html_url", decode.string)
  use base <- decode.field("base", side(full(pin), pin.base))
  use head <- decode.field("head", side(full(pin), pin.branch))
  decode.success(
    case
      number > 0
      && state == "open"
      && address == link(pin, number)
      && base == #(True, pin.start)
      && head.0
      && sha(head.1)
      && head.1 != pin.start
    {
      True -> Ok(Pull(number, head.1))
      False -> Error(Mismatch)
    },
  )
}

pub fn detail(pin: Pin, number: Int, text: String) -> Result(Pull, Problem) {
  use decoded <- result.try(parse(text, details(pin)))
  use pull <- result.try(decoded)
  case pull.number == number {
    True -> Ok(pull)
    False -> Error(Mismatch)
  }
}

/// Once a send might have reached GitHub, even zero matches is uncertain.
pub fn discover(pin: Pin, text: String) -> Result(Pull, Problem) {
  use found <- result.try(parse(text, decode.list(details(pin))))
  case found {
    [Ok(pull)] if pull.head == pin.head -> Ok(pull)
    _ -> Error(Ambiguous)
  }
}

pub fn absent(text: String) -> Result(Nil, Problem) {
  use found <- result.try(parse(text, decode.list(decode.dynamic)))
  case found {
    [] -> Ok(Nil)
    _ -> Error(Ambiguous)
  }
}

pub type Fields =
  List(#(String, Json))

/// One line of a call list for a tool of the `forge` server.
pub fn line(tool: String, arguments: Fields, expects: Fields) -> String {
  let more = case expects {
    [] -> []
    _ -> [#("expect", json.object(expects))]
  }
  json.object([
    #("tool", json.string("forge/" <> tool)),
    #("arguments", json.object(arguments)),
    ..more
  ])
  |> json.to_string
}

fn target(pin: Pin) -> Fields {
  [#("owner", json.string(pin.owner)), #("repo", json.string(pin.repo))]
}

const page_size = 100

fn page(pin: Pin) -> Fields {
  [#("page", json.int(1)), #("perPage", json.int(page_size)), ..target(pin)]
}

pub fn search(pin: Pin) -> String {
  line(
    "search_repositories",
    [#("query", json.string("repo:" <> full(pin) <> " is:public"))],
    [
      #("/total_count", json.int(1)),
      #("/incomplete_results", json.bool(False)),
      #("/items/0/id", json.int(pin.id)),
      #("/items/0/full_name", json.string(full(pin))),
      #("/items/0/private", json.bool(False)),
      #("/items/0/fork", json.bool(False)),
    ],
  )
}

pub fn lookup(pin: Pin) -> String {
  line(
    "list_pull_requests",
    [
      #("head", json.string(pin.owner <> ":" <> pin.branch)),
      #("state", json.string("all")),
      ..page(pin)
    ],
    [],
  )
}

fn commit(pin: Pin, ref: String, expected: String) -> String {
  line(
    "get_commit",
    [
      #("sha", json.string(ref)),
      #("detail", json.string("none")),
      ..target(pin)
    ],
    [
      #("/sha", json.string(expected)),
      #("/html_url", json.string(url(pin) <> "/commit/" <> expected)),
    ],
  )
}

pub type Plan {
  Plan(
    repository: String,
    base: String,
    head: String,
    lookup: String,
    create: String,
  )
}

pub fn plan(pin: Pin) -> Plan {
  let create =
    line(
      "create_pull_request",
      [
        #("base", json.string(pin.base)),
        #("head", json.string(pin.branch)),
        #("title", json.string("Update from " <> pin.branch)),
        ..target(pin)
      ],
      [],
    )
  Plan(
    search(pin),
    commit(pin, pin.base, pin.start),
    commit(pin, pin.branch, pin.head),
    lookup(pin),
    create,
  )
}

/// Both ends build the same five lines; no caller-supplied list defines a pin.
pub fn publication(
  task: String,
  operation: String,
  plan: Plan,
) -> #(String, String) {
  let lines =
    string.join(
      [plan.repository, plan.base, plan.head, plan.lookup, plan.create],
      "\n",
    )
  let digest =
    crypto.hash(crypto.Sha256, <<task:utf8, 0, operation:utf8, 0, lines:utf8>>)
    |> bit_array.base16_encode
    |> string.lowercase
  #("change-" <> digest, lines)
}

pub fn read_pull(pin: Pin, number: Int, method: String) -> String {
  line(
    "pull_request_read",
    [
      #("method", json.string(method)),
      #("pullNumber", json.int(number)),
      ..page(pin)
    ],
    [],
  )
}

pub fn actions(pin: Pin) -> String {
  let filter =
    json.object([
      #("branch", json.string(pin.branch)),
      #("event", json.string("pull_request")),
    ])
  line(
    "actions_list",
    [
      #("method", json.string("list_workflow_runs")),
      #("workflow_runs_filter", filter),
      ..page(pin)
    ],
    [],
  )
}
