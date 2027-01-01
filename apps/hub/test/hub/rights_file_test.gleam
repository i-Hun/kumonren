//// What a rights file keeps of quarantines and of withdrawals from wiki pages.

import agent_fence
import autonomy_ceiling
import autonomy_store
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/set
import gleam/string
import hub/agent_support
import hub/company_people
import hub/operator.{Restored, RightsNow}
import hub/restore_limits
import hub/rights_file.{Newer}
import hub/support
import hub/written_agent
import person_autonomy
import pog
import rights
import simplifile
import storage
import wiki
import wiki_page as page

fn newer(
  quarantined: List(#(String, String)),
  withdrawn: List(#(String, String)),
) -> rights_file.Newer {
  Newer([], [], [], [], quarantined, withdrawn, [], None, None)
}

pub fn a_restored_database_hears_of_quarantines_and_withdrawals_again_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("bad")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let title = support.fresh("title")
  let subject =
    wiki.Subject(
      scope: "team/" <> support.fresh("t"),
      kind: page.Project,
      agent: "",
      title:,
    )
  // A source is any text of one or more lines.
  let source = "memory:one\tof\ntwo"
  let assert Ok(id) =
    wiki.record(database, subject, [
      #("taken out since", source),
      #("still true", "memory:2"),
    ])
  let later = newer([#("company", name)], [#(id, source)])

  let assert Ok(done) = {
    use transaction <- storage.transaction(database, fn(failure) { failure })
    rights_file.redo(transaction, later, "installation")
  }
  assert done == #(1, 1, 0)
  assert agent_fence.blocked(database, "company", name) == Ok(True)
  let assert Ok(found) =
    wiki.read(
      database,
      id,
      scopes: [subject.scope],
      sections: page.EverySection,
    )
  let assert [version, ..] = found.history
  assert list.map(version.statements, fn(one) { one.text }) == ["still true"]
  // Once more changes nothing.
  let assert Ok(again) = {
    use transaction <- storage.transaction(database, fn(failure) { failure })
    rights_file.redo(transaction, later, "installation")
  }
  assert again == #(0, 0, 0)

  // And the file of this installation now says both.
  let assert Ok(lines) = rights_file.marks(database)
  let assert Ok(read) = rights_file.parse(rights_file.write(lines))
  assert list.contains(read.quarantined, #("company", name))
  assert list.contains(read.withdrawn, #(id, source))
  assert string.starts_with(rights_file.write(lines), "kumonren-rights\t1\n")
}

type Export {
  Exported(String)
  Unavailable(storage.Failure)
}

pub fn restore_reconciles_retirement_and_safer_person_autonomy_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh("agent")
  let already_retired = support.fresh("retired")
  let person = company_people.someone(database, "Ada").id
  let scope = "personal/" <> person
  let required = "fixture/review"
  let inherited = "fixture/inherited"
  let allowed = "fixture/allowed"
  let newer_only = "fixture/newer-only"
  let older_ask = "fixture/older-ask"
  let following = support.fresh("following")
  let explicit = support.fresh("explicit")
  let chosen =
    person_autonomy.Conversation(
      person_autonomy.Chosen(person_autonomy.Yolo),
      Some("Handle this conversation on your own."),
    )
  agent_support.publish(database, scope, name, 1, "", "Help.")
  agent_support.publish(database, scope, already_retired, 1, "", "Help.")

  let assert Error(Exported(export)) = {
    use tx <- storage.long_transaction(database, Unavailable)
    let assert Ok(Nil) =
      agent_fence.record_retirement(
        tx,
        scope,
        name,
        1,
        retired: True,
        actor: person,
      )
    let assert Ok(Nil) =
      autonomy_store.choose_mode(tx, person:, mode: person_autonomy.Limited)
    set_aspect(tx, person, person_autonomy.Skill)
    set_tool(tx, person, required, person_autonomy.AskMe)
    set_tool(tx, person, allowed, person_autonomy.AgentDecides)
    set_tool(tx, person, newer_only, person_autonomy.AgentDecides)
    // Keep the captured synthetic state, not its writes.
    let assert Ok(contents) = operator.run(tx, RightsNow)
    Error(Exported(contents))
  }
  let assert Ok(Nil) =
    agent_fence.record_retirement(
      database,
      scope,
      already_retired,
      1,
      retired: True,
      actor: person,
    )
  let assert Ok(Nil) = {
    use tx <- storage.transaction(database, autonomy_store.NotStored)
    let assert Ok(Nil) =
      autonomy_store.choose_mode(tx, person:, mode: person_autonomy.Yolo)
    set_aspect(tx, person, person_autonomy.Mem)
    set_tool(tx, person, inherited, person_autonomy.AgentDecides)
    set_tool(tx, person, allowed, person_autonomy.AgentDecides)
    set_tool(tx, person, older_ask, person_autonomy.AskMe)
    autonomy_store.set_conversation(
      tx,
      person:,
      session_id: explicit,
      value: Some(chosen),
    )
  }

  let file = "build/" <> support.fresh("rights") <> ".tsv"
  let assert Ok(Nil) = simplifile.write(file, export <> "\n")
  let context = support.hub(database, None)
  let ask = person_autonomy.AskMe
  list.each([Some(file), Some(file), None], fn(file) {
    let assert Ok(_) = operator.run(database, Restored(file))
    list.each([name, already_retired], fn(agent) {
      assert written_agent.may_choose(
          context,
          person,
          None,
          scope <> "/" <> agent,
        )
        == Error(written_agent.NotThere)
    })
    let assert Ok(settings) = autonomy_store.settings(database, person:)
    assert settings.mode == person_autonomy.Limited
    let assert Ok(None) =
      autonomy_store.conversation(database, session_id: following)
    let policy =
      person_autonomy.resolve(person_autonomy.Unlimited, settings, None)
    let assert Ok(Some(conversation)) =
      autonomy_store.conversation(database, session_id: explicit)
    assert conversation == chosen
    let chosen_policy =
      person_autonomy.resolve(
        person_autonomy.Unlimited,
        settings,
        Some(conversation.mode),
      )
    assert person_autonomy.value(chosen_policy, person_autonomy.Final)
      == person_autonomy.AgentDecides
    assert person_autonomy.value(chosen_policy, person_autonomy.Mem) == ask
    assert person_autonomy.value(chosen_policy, person_autonomy.Skill) == ask
    assert person_autonomy.value(policy, person_autonomy.Skill) == ask
    assert person_autonomy.value(policy, person_autonomy.Mem) == ask
    assert person_autonomy.value(policy, person_autonomy.Final) == ask
    assert person_autonomy.tool_value(policy, required, person_autonomy.Undo)
      == ask
    assert person_autonomy.tool_value(policy, inherited, person_autonomy.Final)
      == ask
    assert person_autonomy.tool_value(policy, allowed, person_autonomy.Undo)
      == person_autonomy.AgentDecides
    assert person_autonomy.tool_value(policy, newer_only, person_autonomy.Final)
      == ask
    assert person_autonomy.tool_value(policy, older_ask, person_autonomy.Undo)
      == ask
    let capped =
      person_autonomy.resolve(person_autonomy.ReadOnly, settings, None)
    assert person_autonomy.tool_value(capped, allowed, person_autonomy.Undo)
      == ask
  })
  let assert Ok([_]) = agent_fence.retirements(database, scope, name)
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

pub fn restoring_newer_full_mode_does_not_raise_the_personal_default_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Ada").id
  let assert Error(Exported(export)) = {
    use tx <- storage.long_transaction(database, Unavailable)
    let assert Ok(Nil) =
      autonomy_store.choose_mode(tx, person:, mode: person_autonomy.Yolo)
    set_aspect(tx, person, person_autonomy.Mem)
    let assert Ok(contents) = operator.run(tx, RightsNow)
    Error(Exported(contents))
  }
  let file = "build/" <> support.fresh("rights") <> ".tsv"
  let assert Ok(Nil) = simplifile.write(file, export)
  let assert Ok(_) = operator.run(database, Restored(Some(file)))
  let assert Ok(settings) = autonomy_store.settings(database, person:)
  assert settings.mode == person_autonomy.default_mode
  let policy =
    person_autonomy.resolve(person_autonomy.Unlimited, settings, None)
  assert person_autonomy.value(policy, person_autonomy.Final)
    == person_autonomy.AskMe
  assert person_autonomy.value(policy, person_autonomy.Mem)
    == person_autonomy.AskMe
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

/// A newer file lowers Yolo to its mode. Files from before the three levels say
/// `normal`.
pub fn a_newer_file_lowers_yolo_to_the_mode_it_names_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Ada").id
  let exported = fn(mode) {
    let assert Error(Exported(export)) = {
      use tx <- storage.long_transaction(database, Unavailable)
      let assert Ok(Nil) = autonomy_store.choose_mode(tx, person:, mode:)
      let assert Ok(contents) = operator.run(tx, RightsNow)
      Error(Exported(contents))
    }
    export
  }
  let limited = exported(person_autonomy.Limited)
  let old = string.replace(limited, "limited", "normal")
  assert old != limited
  use #(export, mode) <- list.each([
    #(exported(person_autonomy.Full), person_autonomy.Full),
    #(old, person_autonomy.Limited),
    #(exported(person_autonomy.Yolo), person_autonomy.Yolo),
  ])
  let assert Ok(Nil) =
    autonomy_store.choose_mode(database, person:, mode: person_autonomy.Yolo)
  let file = "build/" <> support.fresh("rights") <> ".tsv"
  let assert Ok(Nil) = simplifile.write(file, export)
  let assert Ok(_) = operator.run(database, Restored(Some(file)))
  let assert Ok(settings) = autonomy_store.settings(database, person:)
  assert settings.mode == mode
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

fn set_aspect(
  tx: pog.Connection,
  person: String,
  aspect: person_autonomy.Aspect,
) -> Nil {
  let assert Ok(Nil) =
    autonomy_store.set_aspect(
      tx,
      person:,
      level: person_autonomy.Unlimited,
      aspect:,
      value: person_autonomy.AskMe,
    )
  Nil
}

fn set_tool(
  tx: pog.Connection,
  person: String,
  tool: String,
  value: person_autonomy.Value,
) -> Nil {
  let assert Ok(Nil) =
    autonomy_store.set_tool(tx, person:, tool:, value: Some(value))
  Nil
}

pub fn the_protection_section_has_an_explicit_presence_contract_test() -> Nil {
  let header = "kumonren-rights\t1\n"
  let section = "protections\t1\n"
  let retirement = "retired\tcompany\tfixture\t2\n"
  let person =
    "person-autonomy\tfixture-person\t{\"ask\":[\"final\"],\"tools\":{\"fixture/review\":\"ask\"}}\n"
  let text = header <> section <> retirement <> person <> "end\t3\n"
  let assert Ok(Newer(protections: Some(_), ..)) = rights_file.parse(text)
  let assert Ok(Newer(protections: Some(_), ..)) =
    rights_file.parse(header <> section <> "end\t1\n")
  assert rights_file.parse(header <> retirement <> "end\t1\n")
    == Error(rights_file.UnknownLine(string.drop_end(retirement, 1)))
  assert rights_file.parse(
      header <> section <> retirement <> retirement <> "end\t3\n",
    )
    == Error(rights_file.UnknownLine(string.drop_end(retirement, 1)))
  assert rights_file.parse(header <> section <> retirement <> "end\t1\n")
    == Error(rights_file.OtherLineCount)
}

pub fn older_rights_files_do_not_claim_to_compare_protections_test() -> Nil {
  use database <- support.with_database
  let file = "build/" <> support.fresh("rights") <> ".tsv"
  let legacy = "kumonren-rights\t1\nend\t0\n"
  let assert Ok(Newer(protections: None, ..)) = rights_file.parse(legacy)
  let assert Ok(export) = operator.run(database, RightsNow)
  let assert Ok(Newer(protections: Some(_), ..)) = rights_file.parse(export)
  assert string.starts_with(
    export,
    "kumonren-rights\t1\nprotections\t1\npolicy\t1\n",
  )
  let assert Ok(Nil) = simplifile.write(file, legacy)
  let assert Ok(report) = operator.run(database, Restored(Some(file)))
  assert string.contains(
    report,
    "protections: not compared (older rights file)",
  )
  let assert Ok(report) = operator.run(database, Restored(None))
  assert string.contains(report, "protections: not compared (no rights file)")
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

/// Without this an installation with an auditor or an operator could not be
/// restored.
pub fn an_auditor_is_kept_through_a_restore_test() -> Nil {
  kept_through_a_restore(rights.Auditor, "auditor")
}

pub fn an_operator_is_kept_through_a_restore_test() -> Nil {
  kept_through_a_restore(rights.Operator, "operator")
}

fn kept_through_a_restore(role: rights.Role, word: String) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let ann = company_people.someone(database, "Ann").id
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "company",
      member: ann,
      role: Some(role),
      seen: 0,
      person: admin,
    )
  let assert Ok(before) = operator.run(database, RightsNow)
  assert string.contains(before, "role\tcompany\t" <> ann <> "\t" <> word)
  let file = "build/" <> support.fresh("rights") <> ".tsv"
  let assert Ok(Nil) = simplifile.write(file, before)
  let assert Ok(report) = operator.run(database, Restored(Some(file)))
  assert string.contains(report, "rights: 0 roles withdrawn or lowered")
  let assert Ok(Nil) = simplifile.delete(file)
  let assert Ok(held) = rights.current_roles(database)
  assert list.contains(held, #("company", ann, word))
}

/// A team has no operators and no auditors, the company no members.
pub fn a_file_with_a_role_that_its_scope_cannot_have_is_refused_whole_test() -> Nil {
  list.each(
    [
      "team/sales\tann\tauditor", "team/sales\tann\toperator",
      "company\tann\tmember", "personal/ann\tann\tlead", "sales\tann\tlead",
    ],
    fn(role) {
      let line = "role\t" <> role
      assert rights_file.parse("kumonren-rights\t1\n" <> line <> "\nend\t1\n")
        == Error(rights_file.UnknownLine(line))
    },
  )
}

pub fn a_refused_file_leaves_the_roles_as_they_were_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let store = rights.postgres(database)
  let #(ann, bob) = #(
    company_people.someone(database, "Ann").id,
    company_people.someone(database, "Bob").id,
  )
  let give = fn(member, role) {
    let assert Ok(_) =
      rights.change_role(
        store,
        scope: "company",
        member:,
        role: Some(role),
        seen: 0,
        person: admin,
      )
  }
  let _ = give(ann, rights.Operator)
  let assert Ok(exported) = operator.run(database, RightsNow)
  // A restore of the file without this would take it away again.
  let _ = give(bob, rights.Auditor)
  let refused =
    string.replace(
      exported,
      "role\tcompany\t" <> ann <> "\toperator",
      "role\tteam/sales\t" <> ann <> "\toperator",
    )
  assert refused != exported
  let file = "build/" <> support.fresh("refused") <> ".tsv"
  let assert Ok(Nil) = simplifile.write(file, refused)
  let assert Ok(before) = rights.current_roles(database)
  let assert Error(_) = operator.run(database, Restored(Some(file)))
  assert rights.current_roles(database) == Ok(before)
  let assert Ok(Nil) = simplifile.delete(file)
  Nil
}

/// The strictest limit wins, and a newer hub does not lose one that the backup
/// did not have yet.
pub fn a_restore_keeps_the_newer_limits_of_teams_and_cards_test() -> Nil {
  use database <- support.with_database
  let team = "team/" <> support.fresh("limits")
  let person = support.fresh("limits")
  let put = fn(board, task, level) {
    use tx <- storage.transaction(database, fn(failure) { failure })
    autonomy_ceiling.set(tx, board:, task:, level:)
  }
  let assert Ok(_) = put(team, None, person_autonomy.ReversibleOnly)
  let assert Ok(_) = put(team, Some("card"), person_autonomy.ReadOnly)
  let assert Ok(_) = put("person/" <> person, None, person_autonomy.ReadOnly)
  let assert Ok(lines) = restore_limits.lines(database, set.new())
  let newer =
    list.filter(lines, fn(line) {
      list.contains(line, team) || list.contains(line, "person/" <> person)
    })
    |> list.fold(dict.new(), fn(limits, line) {
      let assert ["autonomy-limit", ..limit] = line
      let assert Ok(limits) = restore_limits.read(limits, limit)
      assert restore_limits.read(limits, limit)
        == Error(person_autonomy.UnknownLevel)
      limits
    })
  assert dict.size(newer) == 3
  // The backup had another limit of the team and none of the others.
  let assert Ok(_) = put(team, None, person_autonomy.ReadOnly)
  let assert Ok(_) = put(team, Some("card"), person_autonomy.Unlimited)
  let assert Ok(_) = put("person/" <> person, None, person_autonomy.Unlimited)
  let assert Ok(Nil) =
    restore_limits.reconcile(database, newer, set.from_list([person]))
  let assert Ok(limits) = autonomy_ceiling.of_board(database, team)
  assert limits.board == person_autonomy.ReadOnly
  assert autonomy_ceiling.of_task(limits, "card") == person_autonomy.ReadOnly
  let assert Ok(limits) =
    autonomy_ceiling.of_board(database, "person/" <> person)
  assert autonomy_ceiling.none(limits)
}
