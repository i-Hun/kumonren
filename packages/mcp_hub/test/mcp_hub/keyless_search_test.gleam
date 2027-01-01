//// The texts of the search services that `deploy/compose` switches on without a
//// key: the catalog takes them, and a tool that reads a page says so.

import gleam/list
import gleam/option.{Some}
import mcp_hub/catalog
import mcp_hub/server_text
import simplifile

const folder = "../../deploy/compose/web/"

pub fn the_catalog_takes_every_keyless_search_test() -> Nil {
  use name <- list.each(["exa", "parallel", "keenable", "firecrawl"])
  let assert Ok(body) = simplifile.read(folder <> name <> ".json")
  let assert Ok(server) = server_text.read(body)
  assert server.key == catalog.Shared
  let assert [_search, page] = server.tools
  let assert Some(_) = page.opens
  Nil
}
