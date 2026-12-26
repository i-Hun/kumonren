//// Who is offered to change a record, as the pages of the hub read it.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/memory_view
import hub/support
import memory
import people
import rights

pub fn a_team_record_is_offered_to_its_sharer_and_to_a_lead_test() -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let context = support.hub(db, None)
  let sharer = company_people.someone(db, "Sharer")
  let lead = company_people.someone(db, "Lead")
  let member = company_people.someone(db, "Member")
  let team = company_people.team_of(db, admin, sharer.id)
  let roles = [#(lead, rights.Lead), #(member, rights.Member)]
  list.each(roles, fn(one) {
    let assert Ok(_) =
      rights.change_role(
        rights.postgres(db),
        scope: "team/" <> team,
        member: { one.0 }.id,
        role: Some(one.1),
        seen: 0,
        person: admin,
      )
  })
  let store = memory.postgres(db)
  let own = support.fresh("m")
  let assert Ok(_) =
    memory.add(store, person: sharer.id, record_id: own, text: "Shared.")
  let assert Ok(_) =
    memory.share(
      store,
      person: sharer.id,
      record_id: own,
      team:,
      copy_id: support.fresh("m"),
    )
  let shown = fn(person: people.Person) {
    let assert Ok(records) =
      memory.team_records(store, person: person.id, team:)
    let assert Ok(reader) = memory_view.reader(context, person, records)
    let assert [record] = records
    let text = json.to_string(memory_view.listed(reader, record))
    assert string.contains(text, "\"author_name\":\"Sharer\"")
    string.contains(text, "\"may_change\":true")
  }
  assert shown(sharer)
  assert shown(lead)
  assert !shown(member)
}
