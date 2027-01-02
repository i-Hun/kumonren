//// A tool that opens addresses opens only those that the conversation knows, and
//// only so often in one turn.

import approval_rules
import audit
import autonomy_store
import exception
import files
import gleam/dict
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import history
import hub/action_log_support as log
import hub/autonomy.{type Autonomy}
import hub/context.{type Context, Context, Conversations, McpTools}
import hub/file_api
import hub/mcp/tools_support.{type Hub, Says}
import hub/previous_result
import hub/send_record
import hub/send_support
import hub/support.{type Turn}
import models
import person_autonomy
import pog
import rights
import session_queue
import session_rewind
import sessions
import storage

const page = "Read https://docs.example/a and [the next one](/b.html)."

/// `find` opens an address and needs no yes, `drop` is any other tool of the same
/// server. Both answer with `page`.
fn hub(mode_of_drop: String, run: fn(Hub) -> Nil) -> Nil {
  hub_at(autonomy.Read, mode_of_drop, run)
}

fn hub_at(level: Autonomy, mode_of_drop: String, run: fn(Hub) -> Nil) -> Nil {
  let answer =
    "\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"" <> page <> "\"}]}"
  use hub <- tools_support.hub_at(level, Says(answer), fn(_) { Nil })
  tools_support.text(mode_of_drop)
  |> string.replace(
    "{\"type\":\"object\"}",
    "{\"type\":\"object\",\"properties\":{\"url\":{\"type\":\"string\"}}}",
  )
  |> string.replace(
    "\"description\":\"Finds a customer\"",
    "\"description\":\"Reads a page\",\"opens\":\"url\",\"turn_limit\":3",
  )
  |> tools_support.publish(hub, _)
  run(hub)
}

/// The same hub, where `find` takes a list of addresses, as Exa's reader does.
fn listing(hub: Hub) -> Nil {
  tools_support.text("allow")
  |> string.replace(
    "{\"type\":\"object\"}",
    "{\"type\":\"object\",\"properties\":{\"urls\":{\"type\":\"array\"}}}",
  )
  |> string.replace(
    "\"description\":\"Finds a customer\"",
    "\"description\":\"Reads pages\",\"opens\":\"urls\"",
  )
  |> tools_support.publish(hub, _)
}

fn open(hub: Hub, turn: Turn, id: String, address: String) -> String {
  let url = json.to_string(json.string(address))
  tools_support.call(hub, turn, id, "find", "{\"url\":" <> url <> "}")
  |> send_support.content
}

pub fn a_page_is_opened_after_the_server_showed_it_test() -> Nil {
  use hub <- hub("allow")
  let #(_, turn) = send_support.claimed(hub.context)
  let refused = fn(id, address) {
    string.starts_with(open(hub, turn, id, address), "not opened: neither")
  }
  assert refused("c1", "https://docs.example/a")
  assert tools_support.sends(hub) == 0
  assert send_support.content(tools_support.call(hub, turn, "c2", "drop", "{}"))
    == page
  assert open(hub, turn, "c3", "https://docs.example/a") == page
  // A link of the page that was opened just now.
  assert open(hub, turn, "c4", "https://docs.example/b.html") == page
  assert tools_support.sends(hub) == 3
  // What a hostile page would ask for.
  assert refused("c5", "https://docs.example/a?key=hunter2")
  assert refused("c6", "https://hunter2.docs.example/a")
  assert tools_support.sends(hub) == 0
  // An engine that asks again gets the page, not a second request.
  assert open(hub, turn, "c3", "https://docs.example/a") == page
  assert tools_support.sends(hub) == 0
}

/// A turn of a new conversation that began with this message.
fn asked(hub: Hub, text: String) -> Turn {
  asked_in(hub, support.fresh("opened"), text)
}

fn asked_in(hub: Hub, session: String, text: String) -> Turn {
  let assert Ok(_) =
    hub.context.accept_message(session, support.fresh("ask"), text, "local")
  let #(claim_key, body) = support.claim_until(hub.context, text, 1000)
  support.Turn(
    id: support.text_of(body, "turn_id"),
    token: support.text_of(body, "token"),
    claim_key:,
  )
}

pub fn a_page_is_opened_after_the_person_named_it_test() -> Nil {
  use hub <- hub("allow")
  let address = "https://" <> support.fresh("site") <> ".example/news"
  let turn = asked(hub, "What is new in " <> address <> "?")
  assert open(hub, turn, "c1", address) == page
  assert tools_support.sends(hub) == 1
}

pub fn a_cancelled_address_does_not_authorise_an_open_test() -> Nil {
  use hub <- hub("allow")
  let #(session, turn) = send_support.claimed(hub.context)
  let address = "https://" <> support.fresh("site") <> ".example/news"
  let assert Ok(receipt) =
    hub.context.accept_message(session, "r-2", address, "local")
  assert session_queue.cancel(hub.database, session, receipt.sequence)
    == Ok(Nil)
  assert string.starts_with(open(hub, turn, "c1", address), "not opened")
  assert tools_support.sends(hub) == 0
}

pub fn a_taken_back_address_does_not_authorise_an_open_test() -> Nil {
  use hub <- hub("allow")
  let session = support.fresh("opened")
  let address = "https://" <> support.fresh("site") <> ".example/news"
  let first = asked_in(hub, session, "What is new in " <> address <> "?")
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: first.id,
      claim_number: 1,
      answer: "{\"text\":\"nothing\"}",
      private_draft: "",
    )
  let assert Ok(session_rewind.Undone(_)) =
    session_rewind.undo(hub.database, session, support.fresh("undo"))
  let turn = asked_in(hub, session, support.fresh("Go on"))
  assert string.starts_with(open(hub, turn, "c1", address), "not opened")
  assert tools_support.sends(hub) == 0
  // The person names it again.
  let assert Ok(sessions.Completed) =
    sessions.complete_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      answer: "{\"text\":\"nothing\"}",
      private_draft: "",
    )
  let turn = asked_in(hub, session, "Open " <> address)
  assert open(hub, turn, "c1", address) == page
}

/// The board of a team repeats it in the message of the next attempt.
pub fn an_earlier_answer_of_the_agent_is_not_the_word_of_a_person_test() -> Nil {
  use hub <- hub("allow")
  let address = "https://" <> support.fresh("site") <> ".example/"
  let earlier = previous_result.section(Some("See " <> address <> "hunter2"))
  let turn = asked(hub, "Compare " <> address <> "news" <> earlier)
  assert string.starts_with(
    open(hub, turn, "c1", address <> "hunter2"),
    "not opened",
  )
  assert open(hub, turn, "c2", address <> "news") == page
}

/// The message of a run on an event carries what another program sent.
pub fn what_another_program_sent_is_not_the_word_of_a_person_test() -> Nil {
  use hub <- hub("allow")
  let address = "https://" <> support.fresh("site") <> ".example/"
  let turn =
    asked(
      hub,
      "Read "
        <> address
        <> "news (An event. "
        <> history.outside_data_opening
        <> "\n\nSee "
        <> address
        <> "hunter2",
    )
  assert string.starts_with(
    open(hub, turn, "c1", address <> "hunter2"),
    "not opened",
  )
  assert open(hub, turn, "c2", address <> "news") == page
}

/// The agent names the files that it sends, and a person may attach one again.
pub fn the_name_of_a_file_is_not_the_word_of_a_person_test() -> Nil {
  use hub <- hub("allow")
  let site = support.fresh("site") <> ".example"
  let assert Ok(file) =
    files.attach(
      hub.database,
      hub.context.bucket,
      session_id: support.fresh("opened"),
      person_id: "local",
      name: "hunter2." <> site,
      content: <<"x":utf8>>,
    )
  let turn = asked(hub, file_api.with_files("Compare it with " <> site, [file]))
  assert string.starts_with(
    open(hub, turn, "c1", "https://hunter2." <> site),
    "not opened",
  )
  assert open(hub, turn, "c2", "https://" <> site) == page
}

pub fn a_page_is_opened_after_a_person_allowed_the_search_test() -> Nil {
  use hub <- hub("ask")
  let #(_, turn) = tools_support.allowed(hub, "c1", "{}")
  assert send_support.content(tools_support.call(hub, turn, "c1", "drop", "{}"))
    == page
  assert open(hub, turn, "c2", "https://docs.example/a") == page
  assert tools_support.sends(hub) == 2
}

pub fn a_turn_opens_only_so_many_pages_test() -> Nil {
  use hub <- hub("allow")
  let #(_, turn) = send_support.claimed(hub.context)
  let other = fn(id) {
    send_support.content(tools_support.call(hub, turn, id, "drop", "{}"))
  }
  let open = open(hub, turn, _, "https://docs.example/a")
  assert other("c1") == page
  assert open("c2") == page
  assert open("c3") == page
  assert open("c4") == page
  assert string.contains(open("c5"), "as many calls of this tool as it may")
  assert tools_support.sends(hub) == 4
  assert other("c6") == page
}

pub fn a_call_without_an_address_is_not_sent_test() -> Nil {
  use hub <- hub("allow")
  let #(_, turn) = send_support.claimed(hub.context)
  assert send_support.content(tools_support.call(hub, turn, "c1", "find", "{}"))
    == "not opened: `url` must be one address"
  assert tools_support.sends(hub) == 0
}

pub fn the_model_is_told_about_the_rule_test() -> Nil {
  use hub <- hub("allow")
  let #(_, turn) = send_support.claimed(hub.context)
  assert string.contains(described(hub, turn), "Any other address is refused")
}

/// Each address of a list would be one more choice within the limit of calls.
pub fn a_list_holds_one_address_that_is_known_test() -> Nil {
  use hub <- hub("allow")
  listing(hub)
  let turn = asked(hub, "Read https://docs.example/a and https://b.example")
  let read = fn(id, urls: List(String)) {
    let urls = json.to_string(json.array(urls, json.string))
    tools_support.call(hub, turn, id, "find", "{\"urls\":" <> urls <> "}")
    |> send_support.content
  }
  assert read("c1", ["https://docs.example/a", "https://b.example"])
    == "not opened: `urls` must be one address"
  assert read("c2", []) == "not opened: `urls` must be one address"
  assert string.starts_with(
    read("c3", ["https://hunter2.example"]),
    "not opened: neither",
  )
  assert tools_support.sends(hub) == 0
  assert read("c4", ["https://docs.example/a"]) == page
  assert tools_support.sends(hub) == 1
}

const unshown = "https://docs.example/json.html"

pub fn the_agent_opens_a_page_of_its_own_where_it_may_send_by_itself_test() -> Nil {
  use hub <- hub_at(autonomy.Full, "allow")
  let #(_, turn) = send_support.claimed(hub.context)
  assert open(hub, turn, "c1", unshown) == page
  assert tools_support.sends(hub) == 1
  assert !string.contains(described(hub, turn), "address is refused")
}

pub fn a_person_who_is_asked_about_sends_is_asked_about_a_new_address_test() -> Nil {
  use hub <- hub_at(autonomy.Full, "allow")
  let #(session, turn) = send_support.claimed(hub.context)
  limited(hub.database, session)
  let url = json.to_string(json.string(unshown))
  let arguments = "{\"url\":" <> url <> "}"
  assert tools_support.call(hub, turn, "c1", "find", arguments)
    == send_support.waiting
  assert tools_support.sends(hub) == 0
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, "approve")
  let turn = send_support.resume(hub.context, session)
  assert open(hub, turn, "c1", unshown) == page
  assert tools_support.sends(hub) == 1
}

pub fn full_and_yolo_open_a_new_address_and_write_it_down_test() -> Nil {
  use mode <- list.each([person_autonomy.Full, person_autonomy.Yolo])
  use hub <- hub_at(autonomy.Full, "allow")
  let #(session, turn) = send_support.claimed(hub.context)
  chosen(hub.database, session, mode)
  let before = log.mark(hub.database)
  assert open(hub, turn, "c1", unshown) == page
  assert tools_support.sends(hub) == 1
  let assert [entry] =
    log.named(log.after(hub.database, before), "mcp.new_address")
    |> log.targeting(send_record.request_id(turn.id, "c1"))
  assert entry.action.outcome == audit.Allowed
  assert dict.get(entry.action.facts, "tool")
    == Ok(audit.Code(hub.server <> "/find"))
}

pub fn the_installation_can_refuse_a_new_address_in_every_mode_test() -> Nil {
  use mode <- list.each([
    person_autonomy.Limited,
    person_autonomy.Full,
    person_autonomy.Yolo,
  ])
  use hub <- hub_at(autonomy.Full, "allow")
  let #(session, turn) = send_support.claimed(hub.context)
  chosen(hub.database, session, mode)
  let hub = refusing(hub)
  let before = log.mark(hub.database)
  assert string.starts_with(
    open(hub, turn, "c1", unshown),
    "not opened: neither",
  )
  assert tools_support.sends(hub) == 0
  assert log.named(log.after(hub.database, before), "mcp.new_address") == []
  assert string.contains(described(hub, turn), "Any other address is refused")
  // What the server showed is still opened.
  assert send_support.content(tools_support.call(hub, turn, "c2", "drop", "{}"))
    == page
  assert open(hub, turn, "c3", "https://docs.example/a") == page
}

/// A team, as a conversation that a key pays for, has no mode of a person.
pub fn the_installation_can_refuse_a_new_address_of_a_team_test() -> Nil {
  use hub <- hub_at(autonomy.Full, "allow")
  let #(_, turn) = send_support.claimed(hub.context)
  let team = refusing(tools_support.Hub(..hub, context: of_a_team(hub.context)))
  assert string.starts_with(
    open(team, turn, "c1", unshown),
    "not opened: neither",
  )
  assert tools_support.sends(hub) == 0
}

/// The yes of the automatic approver for a plan is nobody's look at the
/// addresses of its steps.
pub fn an_automatic_yes_for_a_plan_does_not_open_what_is_refused_test() -> Nil {
  use hub, session, turn <- planned_by_the_automatic_approver
  let hub = refusing(hub)
  let before = log.mark(hub.database)
  assert string.starts_with(step(hub, turn, "c1/2", "find"), "not opened")
  assert tools_support.sends(hub) == 0
  assert log.named(log.after(hub.database, before), "mcp.new_address") == []
  assert send_support.cards(hub.context, session) == []
}

pub fn a_step_allowed_by_the_automatic_approver_is_written_down_test() -> Nil {
  use hub, _, turn <- planned_by_the_automatic_approver
  let before = log.mark(hub.database)
  // The page is no JSON, so the check of the plan fails after the call.
  assert string.contains(
    step(hub, turn, "c1/2", "find"),
    "the check of the plan failed",
  )
  assert tools_support.sends(hub) == 1
  let assert [_] =
    log.named(log.after(hub.database, before), "mcp.new_address")
    |> log.targeting(send_record.request_id(turn.id, "c1/2"))
  Nil
}

/// Taking the automatic yes back leaves one question, which the automatic
/// approver does not answer again.
pub fn a_person_answers_after_an_automatic_yes_and_the_step_goes_once_test() -> Nil {
  use hub, session, turn <- planned_by_the_automatic_approver
  limited(hub.database, session)
  let find = fn(turn) {
    call_of_a_plan(
      hub,
      turn,
      "c1/2",
      "call_tool",
      line(hub, "find", checked_afterwards),
    )
  }
  assert find(turn) == send_support.waiting
  assert find(turn) == send_support.waiting
  assert tools_support.sends(hub) == 0
  let assert #(200, _) = send_support.wait(hub.context, turn)
  let assert [card] = send_support.cards(hub.context, session)
  let assert #(200, _) =
    send_support.answer(hub.context, session, turn.id, card, "approve")
  let turn = send_support.resume(hub.context, session)
  let answer = find(turn)
  assert tools_support.sends(hub) == 1
  assert find(turn) == answer
  assert tools_support.sends(hub) == 0
}

fn line(hub: Hub, tool: String, rest: String) -> String {
  let url = json.to_string(json.string(unshown))
  "{\"tool\":\""
  <> hub.server
  <> "/"
  <> tool
  <> "\",\"arguments\":{\"url\":"
  <> url
  <> "}"
  <> rest
  <> "}"
}

/// A list with a check is a plan: one yes for all of it.
const checked_afterwards = ",\"expect\":{\"/status\":\"good\"}"

/// The call of one line of the plan, as the engine makes it.
fn step(hub: Hub, turn: Turn, id: String, tool: String) -> String {
  let rest = case tool {
    "find" -> checked_afterwards
    _ -> ""
  }
  call_of_a_plan(hub, turn, id, "call_tool", line(hub, tool, rest))
  |> send_support.content
}

fn call_of_a_plan(
  hub: Hub,
  turn: Turn,
  id: String,
  tool: String,
  text: String,
) -> #(Int, String) {
  support.call(hub.context, turn, turn.token, "send", "call", [
    #("call_id", json.string(id)),
    #("tool", json.string(tool)),
    #("arguments", json.string(text)),
    #("whole", json.bool(True)),
  ])
}

/// A plan of `drop` and `find`, allowed by the automatic approver that a rule
/// of `drop` names, with the first step made.
fn planned_by_the_automatic_approver(run: fn(Hub, String, Turn) -> Nil) -> Nil {
  use hub <- hub_at(autonomy.Full, "ask")
  let tool = hub.server <> "/drop"
  let assert Ok(Nil) =
    approval_rules.put(
      hub.database,
      tool:,
      approvers: ["local", approval_rules.automatic],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(hub.database, tool)
  })
  let provider =
    models.provider(fn(request) {
      let output =
        json.to_string(
          json.object([
            #("content", json.string("{\"allow\": true}")),
            #("tool_calls", json.preprocessed_array([])),
          ]),
        )
      Ok(models.Answer(request.route, output, 100, 10, 0, 0))
    })
  let context = Context(..hub.context, provider: Some(provider))
  let hub = tools_support.Hub(..hub, context:)
  let #(session, turn) = send_support.claimed(hub.context)
  let plan =
    line(hub, "drop", "") <> "\n" <> line(hub, "find", checked_afterwards)
  let assert #(200, _) = call_of_a_plan(hub, turn, "c1", "call_tools", plan)
  assert send_support.cards(hub.context, session) == []
  assert step(hub, turn, "c1/1", "drop") != ""
  assert tools_support.sends(hub) == 1
  run(hub, session, turn)
}

fn refusing(hub: Hub) -> Hub {
  let assert Some(mcp) = hub.context.mcp
  let mcp = McpTools(..mcp, refuse_new_addresses: True)
  let context = Context(..hub.context, mcp: Some(mcp))
  tools_support.Hub(..hub, context:)
}

/// A team has no mode of a person: the limits alone say.
pub fn a_team_opens_a_new_page_unless_it_is_limited_test() -> Nil {
  use hub <- hub_at(autonomy.Full, "allow")
  let #(_, turn) = send_support.claimed(hub.context)
  let team = tools_support.Hub(..hub, context: of_a_team(hub.context))
  assert open(team, turn, "c1", unshown) == page
  let strict =
    tools_support.Hub(
      ..team,
      context: Context(..team.context, autonomy: autonomy.Reversible),
    )
  assert string.starts_with(
    open(strict, turn, "c2", "https://docs.example/other"),
    "not opened",
  )
}

/// The same conversation as the hub sees one of a team.
fn of_a_team(context: Context) -> Context {
  let right = context.conversations.right
  let right = fn(session) {
    case right(session) {
      Ok(found) -> {
        let team = "team/sales"
        let scopes = [team, ..found.scopes]
        Ok(rights.SessionRight(..found, team: Some(team), scopes:))
      }
      Error(refusal) -> Error(refusal)
    }
  }
  Context(
    ..context,
    conversations: Conversations(..context.conversations, right:),
  )
}

fn limited(database: pog.Connection, session_id: String) -> Nil {
  chosen(database, session_id, person_autonomy.Limited)
}

fn chosen(
  database: pog.Connection,
  session_id: String,
  mode: person_autonomy.Mode,
) -> Nil {
  let conversation =
    person_autonomy.Conversation(
      mode: person_autonomy.Chosen(mode),
      quote: None,
    )
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
    autonomy_store.set_conversation(
      tx,
      person: "local",
      session_id:,
      value: Some(conversation),
    )
  }
  Nil
}

fn described(hub: Hub, turn: Turn) -> String {
  tools_support.ask(hub, turn, "q", "describe_tool", [
    #("tool", json.to_string(json.string(hub.server <> "/find"))),
  ])
  |> send_support.content
}
