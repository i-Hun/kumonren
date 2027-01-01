//// The texts of the search services that `deploy/compose` switches on without a
//// key: the catalog of the hub takes each under its name and switches it on.

import gleam/list
import hub/support
import mcp_hub
import people
import simplifile

const folder = "../../deploy/compose/web/"

pub fn the_catalog_takes_every_keyless_search_test() -> Nil {
  use database <- support.with_database
  let catalog = mcp_hub.catalog(database)
  let person = people.local_user.id
  use #(file, name) <- list.each([
    #("exa", "web"),
    #("parallel", "web-parallel"),
    #("keenable", "web-keenable"),
    #("firecrawl", "web-firecrawl"),
  ])
  let assert Ok(body) = simplifile.read(folder <> file <> ".json")
  let assert Ok(mcp_hub.Published(..)) =
    mcp_hub.publish_server(catalog, scope: "company", name:, body:, person:)
  let assert Ok(Nil) =
    mcp_hub.switch_server(
      catalog,
      scope: "company",
      name:,
      to: mcp_hub.on,
      person:,
    )
  Nil
}
