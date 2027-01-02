//// What the model finds in the catalog.

import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub
import mcp_hub/catalog.{Entry, Everybody}
import mcp_hub/catalog_support
import mcp_hub/ports

fn find(scopes: List(String), text: String) -> List(String) {
  let assert Ok(Some(found)) = found(catalog_support.store(), scopes, text)
  list.map(found, fn(tool) { tool.reference })
}

fn found(
  store: mcp_hub.Catalog,
  scopes: List(String),
  text: String,
) -> Result(Option(List(mcp_hub.FoundTool)), mcp_hub.CatalogRefusal) {
  let keys = catalog_support.keys("https://crm.example/mcp")
  mcp_hub.find_tools(store, keys, scopes:, person: "ada", text:, report: fn(_) {
    Nil
  })
}

pub fn the_best_answer_comes_first_test() -> Nil {
  assert find(catalog_support.everything, "find a customer")
    == ["crm/find_customer", "crm/delete_customer"]
  assert find(catalog_support.everything, "delete customer")
    == ["crm/delete_customer", "crm/find_customer"]
  assert find(catalog_support.everything, "отправить письма") == ["mail/send"]
  assert find(catalog_support.everything, "«Письмо» — клиентам!")
    == ["mail/send"]
  assert find(catalog_support.everything, "[delete] {customers}")
    == ["crm/delete_customer", "crm/find_customer"]
  assert found(catalog_support.store(), catalog_support.everything, "")
    == Ok(Some([]))
}

pub fn a_nonempty_catalog_is_read_once_when_no_tool_matches_test() -> Nil {
  let listed = process.new_subject()
  let catalog = catalog_support.store()
  let store =
    ports.Catalog(..catalog, entries: fn() {
      process.send(listed, Nil)
      catalog.entries()
    })
  assert found(store, catalog_support.everything, "weather") == Ok(Some([]))
  assert process.receive(listed, 0) == Ok(Nil)
  assert process.receive(listed, 0) == Error(Nil)
}

pub fn a_narrow_catalog_has_only_its_tools_test() -> Nil {
  let all = catalog_support.everything
  let seen = fn(names) {
    let store = mcp_hub.only(catalog_support.store(), names)
    let assert Ok(Some(found)) = found(store, all, "customer клиенту")
    let found = list.map(found, fn(tool) { tool.reference })
    let is_known = fn(reference) {
      result.is_ok(mcp_hub.describe_tool(store, all, reference))
    }
    let known =
      ["crm/find_customer", "crm/delete_customer", "mail/send"]
      |> list.filter(is_known)
    assert list.sort(found, string.compare) == list.sort(known, string.compare)
    known
  }
  assert seen(["crm/find_customer"]) == ["crm/find_customer"]
  assert seen(["crm/*"]) == ["crm/find_customer", "crm/delete_customer"]
  assert seen(["mail/send", "crm/find"]) == ["mail/send"]
  assert seen(["mail/*", "crm/delete_customer"])
    == ["crm/delete_customer", "mail/send"]
  let empty = mcp_hub.only(catalog_support.store(), [])
  assert found(empty, all, "customer клиенту") == Ok(None)
  // Narrowed once more, it gets nothing back.
  let store =
    catalog_support.store()
    |> mcp_hub.only(["crm/*"])
    |> mcp_hub.only(["mail/*", "crm/find_customer"])
  let is_known = fn(reference) {
    result.is_ok(mcp_hub.describe_tool(store, all, reference))
  }
  assert is_known("crm/find_customer")
  assert !is_known("mail/send")
}

pub fn a_list_of_found_tools_is_short_test() -> Nil {
  let tools =
    list.repeat(Nil, 30)
    |> list.index_map(fn(_, index) {
      "{\"name\":\"report_"
      <> string.inspect(index)
      <> "\",\"description\":\""
      <> string.repeat("long report ", 100)
      <> "\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"}"
    })
  let body =
    "{\"url\":\"http://r/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"r\",\"tools\":["
    <> string.join(tools, ",")
    <> "]}"
  let store =
    ports.Catalog(
      ..catalog_support.store(),
      entries: fn() { Ok([Entry("reports", "installation", Everybody)]) },
      body: fn(_) { Ok(Some(body)) },
    )
  let assert Ok(Some(found)) =
    found(store, catalog_support.everything, "report")
  assert list.length(found) == 8
  assert list.all(found, fn(tool) { string.length(tool.description) == 301 })
}

pub fn a_store_that_does_not_answer_is_not_an_empty_catalog_test() -> Nil {
  let store =
    ports.Catalog(..catalog_support.store(), body: fn(_) {
      Error(ports.StoreUnavailable)
    })
  let unavailable = Error(mcp_hub.CatalogUnavailable)
  assert found(store, catalog_support.everything, "send")
    |> result.replace(Nil)
    == unavailable
  assert mcp_hub.describe_tool(store, catalog_support.everything, "mail/send")
    |> result.replace(Nil)
    == unavailable
  assert mcp_hub.routes(store, fn(_) { Nil }) |> result.replace(Nil)
    == unavailable
}

pub fn a_tool_outside_of_the_scopes_is_not_found_test() -> Nil {
  let store = catalog_support.store()
  assert found(store, ["installation"], "customer") == Ok(Some([]))
  assert found(store, [], "customer") == Ok(None)
}

fn found_in(tools: List(#(String, String)), text: String) -> List(String) {
  let tools =
    list.map(tools, fn(tool) {
      "{\"name\":\""
      <> tool.0
      <> "\",\"description\":\""
      <> tool.1
      <> "\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"}"
    })
  let body =
    "{\"url\":\"http://r/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"r\",\"tools\":["
    <> string.join(tools, ",")
    <> "]}"
  let store =
    ports.Catalog(
      ..catalog_support.store(),
      entries: fn() { Ok([Entry("git", "installation", Everybody)]) },
      body: fn(_) { Ok(Some(body)) },
    )
  let assert Ok(Some(found)) = found(store, catalog_support.everything, text)
  list.map(found, fn(tool) { tool.reference })
}

pub fn a_word_of_most_tools_says_little_test() -> Nil {
  let tools = [
    #("create_page", "Creates the page for the wiki from the text"),
    #("create_pr", "Opens a pull request (PR)"),
    #("search_issues", "Searches the issues"),
    #("list_users", "Lists the people of the company for the admin"),
  ]
  assert found_in(tools, "search for the issue") |> list.first
    == Ok("git/search_issues")
  assert found_in(tools, "open a PR") |> list.first == Ok("git/create_pr")
  // Many tools make reports, one of them has sales.
  let reports =
    list.repeat(#("report", "Makes a report"), 20)
    |> list.index_map(fn(tool, index) {
      #(tool.0 <> "_" <> int.to_string(index), tool.1)
    })
  let tools = [
    #("wait", "Sleeps for the given time"),
    #("numbers", "Sales by week"),
    ..reports
  ]
  assert found_in(tools, "the report for sales") |> list.first
    == Ok("git/numbers")
  assert !list.contains(found_in(tools, "the report for sales"), "git/wait")
}

pub fn words_are_found_in_names_and_other_scripts_test() -> Nil {
  assert found_in([#("findCustomer", "d")], "customer") == ["git/findCustomer"]
  let weather = [#("weather", "查询天气。")]
  assert found_in(weather, "查询天气？") == ["git/weather"]
}

/// More tools are like the word than the list has room for.
pub fn the_word_itself_comes_before_words_like_it_test() -> Nil {
  let repositories =
    list.map(
      ["add", "copy", "drop", "find", "get", "list", "move", "new"],
      fn(verb) { #(verb <> "_repository", "Works with repositories") },
    )
  let tools = [
    #("report", "d"),
    #("wipe", "Deletes the report"),
    ..repositories
  ]
  assert found_in(tools, "report") |> list.take(1) == ["git/report"]
  assert found_in(tools, "git/report") |> list.take(1) == ["git/report"]
  let tools = [#("delegate_task", "d"), #("delete_task", "d")]
  assert found_in(tools, "delete task")
    == ["git/delete_task", "git/delegate_task"]
  let actions = ["add", "build", "copy", "drop", "export", "get", "list", "run"]
  let tools = [
    #("report", "d"),
    ..list.map(actions, fn(action) { #(action <> "_report", "d") })
  ]
  assert found_in(tools, "report") |> list.take(1) == ["git/report"]
  // A word like it in a name is worth more than the word in a description.
  assert found_in([#("a1", "A customer"), #("customers", "d")], "customer")
    == ["git/customers", "git/a1"]
}

pub fn the_name_of_the_server_does_not_matter_for_a_tie_test() -> Nil {
  let tool = fn(name) {
    "{\"url\":\"http://r/mcp\",\"protocol\":\"2026-07-28\",\"key\":\"shared\",\"description\":\"d\",\"tools\":[{\"name\":\""
    <> name
    <> "\",\"description\":\"d\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\"allow\"}]}"
  }
  let store =
    ports.Catalog(
      ..catalog_support.store(),
      entries: fn() {
        Ok([
          Entry("git", "installation", Everybody),
          Entry("long-name", "installation", Everybody),
        ])
      },
      body: fn(entry: catalog.Entry) {
        case entry.name {
          "git" -> Ok(Some(tool("get_report")))
          _ -> Ok(Some(tool("report")))
        }
      },
    )
  let assert Ok(Some(found)) =
    found(store, catalog_support.everything, "report")
  assert list.map(found, fn(tool) { tool.reference })
    == ["long-name/report", "git/get_report"]
}

pub fn an_ending_does_not_hide_a_word_test() -> Nil {
  use #(text, asked) <- list.each([
    #("Lists bugs", "bug"),
    #("Shows a log", "logs"),
    #("Opens a PR", "PRs"),
    #("Splits a PDF", "PDFs"),
    #("Lists all APIs", "api"),
    #("Gets a repository", "list repositories"),
    #("Runs a query", "queries"),
    #("Opens a box", "boxes"),
    #("Finds companies", "company"),
    #("Почта компании", "почту"),
    #("Файл на диске", "файлы"),
    #("Делает отчёт", "отчет"),
  ])
  assert #(text, found_in([#("x", text)], asked)) == #(text, ["git/x"])
}

/// A capital letter in the question changes nothing.
pub fn a_part_of_a_product_name_finds_no_other_product_test() -> Nil {
  let tools = [#("add", "Adds to GitLab"), #("create_long", "Adds to GitHub")]
  assert found_in(tools, "GitHub") == ["git/create_long"]
}

/// Names of tools and products are written in many ways.
pub fn a_name_is_found_whole_and_by_its_parts_test() -> Nil {
  let same = fn(name, asked) {
    use asked <- list.each(asked)
    assert #(asked, found_in([#("x", name)], asked)) == #(asked, ["git/x"])
  }
  same("GitHub", ["github", "GitHub"])
  same("github", ["GitHub"])
  same("PostgreSQL", ["postgresql"])
  same("getPRById", ["PR", "id"])
  same("getPRStatus", ["status", "pr", "getprstatus"])
  same("OAuth2Token", ["token", "oauth2", "oauth2token"])
  same("SHA256", ["sha256"])
  same("ISO8601", ["iso8601"])
  assert found_in([#("HTTP", "Calls APIs")], "p") == []
  assert found_in([#("HTTP", "Calls APIs")], "ap") == []
}

pub fn a_found_tool_says_whether_a_person_is_asked_test() -> Nil {
  let assert Ok(Some(found)) =
    found(catalog_support.store(), catalog_support.everything, "customer")
  assert list.map(found, fn(tool) { #(tool.reference, tool.mode) })
    == [
      #("crm/find_customer", mcp_hub.allow),
      #("crm/delete_customer", mcp_hub.ask),
    ]
}

pub fn a_long_question_is_cut_test() -> Nil {
  let noise = list.repeat("noise", 50_000) |> string.join(" ")
  assert find(catalog_support.everything, "customer " <> noise)
    == ["crm/find_customer", "crm/delete_customer"]
  assert find(catalog_support.everything, noise <> " customer") == []
  let words = "b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 b11 b12 b13 b14 b15 "
  assert find(["team/sales"], words <> "customer") != []
  assert find(["team/sales"], words <> "b16 customer") == []
}

pub fn a_found_tool_says_that_the_person_has_to_connect_first_test() -> Nil {
  let missing = fn(text, person, url) {
    let assert Ok(Some([tool, ..])) =
      mcp_hub.find_tools(
        catalog_support.store_of([#("crm", text)]),
        catalog_support.keys(url),
        scopes: catalog_support.everything,
        person:,
        text: "customer",
        report: fn(_) { Nil },
      )
    tool.not_connected
  }
  let url = "https://crm.example/mcp"
  let personal = catalog_support.personal(catalog_support.crm)
  assert missing(personal, "ada", url) == None
  assert missing(personal, "eve", url) == Some("crm")
  // The key was given for another address.
  assert missing(personal, "ada", "https://crm.example/old") == Some("crm")
  // The key of this server is not the business of a person.
  assert missing(catalog_support.crm, "eve", url) == None
}
