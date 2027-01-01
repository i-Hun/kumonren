//// Unrelated personal state, created and read through the ordinary adapters.

import gleam/list
import gleam/option.{None, Some}
import gleam/uri
import hub/conversation_list_support
import hub/mcp/tools_support
import hub/support
import mcp_hub
import memory
import people
import pog
import sessions

pub fn seed(database: pog.Connection, owner: String) -> fn() -> Nil {
  let context = support.hub(database, None)
  let assert Ok(everybody) = people.everybody(context.people)
  let assert Ok(listed) =
    list.find(everybody, fn(one) { one.person.id == owner })
  let person = listed.person
  let name = support.fresh("conversation")
  let conversation =
    conversation_list_support.say(
      context,
      person,
      None,
      name,
      "Review project notes.",
    )
  let title = "Decisions to revisit"
  let assert #(200, _) =
    conversation_list_support.rename(context, person, name, title)
  let memory_store = memory.postgres(database)
  let record = support.fresh("record")
  let assert Ok(memory.Applied) =
    memory.add(
      memory_store,
      person: owner,
      record_id: record,
      text: "Keep the project notes.",
    )
  let assert Ok(model) =
    sessions.bind_model(database, conversation, support.model)
  assert model == support.model

  let catalog = mcp_hub.catalog(database)
  let keys = tools_support.keys(database)
  let scope = "personal/" <> owner
  let server = support.fresh("saved")
  let body = tools_support.personal(tools_support.text("ask"))
  let assert Ok(mcp_hub.Published(1)) =
    mcp_hub.publish_server(catalog, scope, server, body, owner)
  let callback = "https://hub.example.test/connections/callback/" <> server
  let assert Ok(Some(#(attempt, location))) =
    mcp_hub.begin_person_sign_in(catalog, [scope], server, owner, callback)
  let assert Ok(address) = uri.parse(location)
  let assert Some(query) = address.query
  let assert Ok(fields) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(fields, "state")
  let assert Ok("connected") =
    mcp_hub.finish_person_sign_in(
      catalog,
      keys,
      [scope],
      server,
      owner,
      callback,
      mcp_hub.by_button,
      #(attempt, state, "fixture-code"),
    )

  let conversation_state = fn() {
    let assert Ok([owned]) = context.conversations.of_person(owner)
    let assert Ok(right) = context.conversations.right(conversation)
    let assert Ok([entry]) = sessions.read_session(context.turns, conversation)
    let assert Ok(Some(model)) = sessions.session_model(database, conversation)
    let assert [shown] =
      conversation_list_support.page(context, person, None).shown
    assert shown.title == title
    #(owned, right, entry, model, shown)
  }
  let memory_state = fn() {
    let assert Ok([note]) = memory.records(memory_store, owner)
    note
  }
  let credential_state = fn() {
    let assert Ok([saved]) =
      mcp_hub.list_connections(catalog, keys, [scope], owner, fn(_) { Nil })
    let assert Ok([address]) = keys.connected(owner)
    let assert Ok(servers) = mcp_hub.servers_of(catalog, keys, scopes: [scope])
    let assert Ok(configuration) =
      list.find(servers, fn(one) { one.name == server })
    let assert Ok(tool) =
      mcp_hub.describe_tool(catalog, [scope], server <> "/find")
    // Check the effective secret as a boolean, so a failed assertion cannot print it.
    let key_is_unchanged = case
      mcp_hub.personal_header(keys, tool.server, tool.about, owner)
    {
      Ok(#(header, value)) ->
        header == "authorization" && value == "Bearer at-1"
      Error(_) -> False
    }
    assert key_is_unchanged
    #(saved, address, configuration)
  }
  let original_conversation = conversation_state()
  let original_memory = memory_state()
  let original_credential = credential_state()
  assert original_credential.0.connected
  fn() {
    assert conversation_state() == original_conversation
    assert memory_state() == original_memory
    assert credential_state() == original_credential
  }
}
