//// What an administrator or a person narrowed or deleted since a backup stays
//// so after a restore.

import approval_rules
import egress
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/operator.{Restored, RightsNow}
import hub/support
import memory
import memory_erasure
import model_providers
import people
import pog
import simplifile
import usage
import wiki

pub fn a_restore_does_not_open_what_was_narrowed_since_test() -> Nil {
  use database <- support.with_database
  let team = "team/" <> support.fresh("narrowed")
  let account = support.fresh("account")
  let tool = support.fresh("server") <> "/publish"
  let name = support.fresh("provider")
  let person = people.local_user.id
  let record = support.fresh("record")
  let money = usage.postgres(database)
  let remembered = memory.postgres(database)
  let provider =
    model_providers.stored(
      name,
      model_providers.settings(
        model_providers.openai,
        "https://models.example.com/v1",
        "",
        "",
        model_providers.key,
      ),
      <<1, 2>>,
      [],
      1,
    )
  let cap = fn(limit) {
    let assert Ok(Nil) =
      usage.set_limit(
        money,
        account:,
        period: "month",
        limit_micro: Some(limit),
      )
    Nil
  }
  let add_record = fn() {
    let assert Ok(_) =
      memory.add(remembered, person:, record_id: record, text: "An old fact")
    Nil
  }

  // As the backup has it.
  let assert Ok(Nil) =
    egress.set(database, team, Some(["a.example.com", "b.example.com"]))
  cap(500)
  let assert Ok(Some(_)) =
    model_providers.save(database, provider, revision: None)
  add_record()

  // Taken away since.
  let assert Ok(Nil) = egress.set(database, team, Some(["a.example.com"]))
  cap(1)
  let assert Ok(Nil) =
    approval_rules.put(database, tool:, approvers: ["lead"], person: "ada")
  let assert Ok(True) = model_providers.remove(database, name)
  let assert Ok(Nil) =
    memory.delete(remembered, person, None, record_id: record)
  let file = "build/" <> support.fresh("rights") <> ".tsv"
  let assert Ok(text) = operator.run(database, RightsNow)
  let assert Ok(Nil) = simplifile.write(file, text)

  // The older database.
  let assert Ok(Nil) =
    egress.set(database, team, Some(["a.example.com", "b.example.com"]))
  cap(500)
  let assert Ok(True) = approval_rules.remove(database, tool)
  let assert Ok(Some(_)) =
    model_providers.save(database, provider, revision: None)
  let assert Ok(_) =
    pog.query("delete from memory.deleted_record where record_id = $1")
    |> pog.parameter(pog.text(record))
    |> pog.execute(database)
  add_record()

  let assert Ok(report) = operator.run(database, Restored(Some(file)))
  assert string.contains(report, "1 model providers removed (" <> name <> ")")
  assert egress.find(database, team) == Ok(Some(["a.example.com"]))
  let assert Ok(limits) = usage.limits(database)
  assert list.filter_map(limits, fn(limit) {
      case limit.account == account {
        True -> Ok(limit.limit_micro)
        False -> Error(Nil)
      }
    })
    == [1]
  let assert Ok(rules) = approval_rules.list(database)
  assert list.contains(rules, approval_rules.Rule(tool, ["lead"]))
  let assert Ok(providers) = model_providers.all(database)
  assert !list.any(providers, fn(one) { one.name == name })
  let assert Ok(records) = memory.records(remembered, person:)
  assert !list.any(records, fn(one) { one.record_id == record })
  let assert Ok(deleted) = memory_erasure.deleted(database)
  assert list.contains(deleted, record)

  let assert Ok(True) = approval_rules.remove(database, tool)
  let assert Ok(Nil) = egress.set(database, team, None)
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

pub fn a_restore_keeps_a_record_added_again_after_its_deletion_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  let record = support.fresh("record")
  let remembered = memory.postgres(database)
  let add_record = fn() {
    let assert Ok(_) =
      memory.add(remembered, person:, record_id: record, text: "A fact")
    Nil
  }
  add_record()
  let assert Ok(Nil) =
    memory.delete(remembered, person, None, record_id: record)
  add_record()

  restore(database, rights_now(database))

  let assert Ok(records) = memory.records(remembered, person:)
  assert list.any(records, fn(one) { one.record_id == record })
  let assert Ok(Nil) =
    memory.delete(remembered, person, None, record_id: record)
  Nil
}

pub fn a_restore_retracts_what_came_from_a_deleted_record_test() -> Nil {
  use database <- support.with_database
  let person = people.local_user.id
  let scope = "personal/" <> support.fresh("reader")
  let record = support.fresh("record")
  let remembered = memory.postgres(database)
  let add_record = fn() {
    let assert Ok(_) =
      memory.add(remembered, person:, record_id: record, text: "A fact")
    Nil
  }
  add_record()
  let assert Ok(Nil) =
    memory.delete(remembered, person, None, record_id: record)
  let file = rights_now(database)

  // The older database.
  let assert Ok(_) =
    pog.query("delete from memory.deleted_record where record_id = $1")
    |> pog.parameter(pog.text(record))
    |> pog.execute(database)
  add_record()
  let assert Ok(Nil) = wiki.switch(database, scope, True)
  let assert Ok(_) =
    pog.query(
      "insert into wiki.evidence (scope, record_id, source, body)
       values ($1, $2, 'memory', 'A fact')",
    )
    |> pog.parameter(pog.text(scope))
    |> pog.parameter(pog.text(record))
    |> pog.execute(database)

  restore(database, file)

  let assert Ok(left) =
    pog.query("select 1 from wiki.evidence where record_id = $1")
    |> pog.parameter(pog.text(record))
    |> pog.execute(database)
  assert left.count == 0
  let assert Ok(Nil) = wiki.switch(database, scope, False)
  Nil
}

pub fn a_restore_allows_only_who_both_rules_allow_test() -> Nil {
  use database <- support.with_database
  let narrowed = support.fresh("server") <> "/publish"
  let replaced = support.fresh("server") <> "/publish"
  let put = fn(tool, approvers) {
    let assert Ok(Nil) =
      approval_rules.put(database, tool:, approvers:, person: "ada")
    Nil
  }
  put(narrowed, ["bo", "cy"])
  put(replaced, ["zed"])
  let file = rights_now(database)

  // The older database.
  put(narrowed, ["ada", "bo"])
  put(replaced, ["ada"])

  restore(database, file)

  let assert Ok(rules) = approval_rules.list(database)
  assert list.contains(rules, approval_rules.Rule(narrowed, ["bo"]))
  assert list.contains(rules, approval_rules.Rule(replaced, ["zed"]))
  let assert Ok(True) = approval_rules.remove(database, narrowed)
  let assert Ok(True) = approval_rules.remove(database, replaced)
  Nil
}

pub fn an_older_rule_of_a_tool_does_not_hide_a_stricter_one_test() -> Nil {
  use database <- support.with_database
  let server = support.fresh("server")
  let all = server <> "/*"
  let tool = server <> "/publish"
  let put = fn(tool, approvers) {
    let assert Ok(Nil) =
      approval_rules.put(database, tool:, approvers:, person: "ada")
    Nil
  }
  put(all, ["lead"])
  let file = rights_now(database)

  // The older database.
  let assert Ok(True) = approval_rules.remove(database, all)
  put(tool, ["ada", "lead"])

  restore(database, file)

  let assert Ok(rules) = approval_rules.list(database)
  assert approval_rules.approvers(rules, tool) == Some(["lead"])
  let assert Ok(True) = approval_rules.remove(database, all)
  let assert Ok(True) = approval_rules.remove(database, tool)
  Nil
}

fn rights_now(database: pog.Connection) -> String {
  let file = "build/" <> support.fresh("rights") <> ".tsv"
  let assert Ok(text) = operator.run(database, RightsNow)
  let assert Ok(Nil) = simplifile.write(file, text)
  file
}

fn restore(database: pog.Connection, file: String) -> Nil {
  let assert Ok(_) = operator.run(database, Restored(Some(file)))
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}
