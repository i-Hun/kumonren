//// The merge of similar skills of one owner: the model proposes groups from
//// names and descriptions. One group a pass is merged or proposed for a person
//// to handle. The automatic merge keeps every line and archives its sources.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/curator/apply.{type Source, Source}
import hub/curator/model
import hub/curator/owner
import hub/skill_version
import hub/skills
import registry
import skill_curation.{Rejection}
import skill_curator
import skill_hub

/// `pass` names the run and its rewrite, not the question about grouping.
pub fn run(
  context: Context,
  scope: String,
  pass: String,
) -> Result(Nil, owner.Failure) {
  use settings <- result.try(owner.settings(context, scope))
  use <- bool.guard(!settings.curation || !settings.merging, Ok(Nil))
  use waiting <- result.try(
    skill_curator.proposed_runs(context.database, scope) |> owner.stored,
  )
  use <- bool.guard(
    list.any(waiting, fn(run) { run.kind == "merge" && has_version(run) }),
    Ok(Nil),
  )
  use candidates <- result.try(owner.candidates(context, scope))
  let names = list.map(candidates, fn(skill) { skill.name })
  use <- bool.guard(list.length(names) < 2, Ok(Nil))
  let stores = owner.stores(context)
  // The person who pays for the first of them pays for the question.
  use first <- result.try(
    list.first(candidates) |> result.replace_error(owner.Skills("no skill")),
  )
  use history <- result.try(
    skill_version.history(stores, scope, first.name) |> owner.versioned,
  )
  case owner.payer(context, scope, history), model.chosen(context, settings) {
    Some(person), Ok(chosen) -> {
      let listed =
        json.object([
          #(
            "skills",
            json.array(candidates, fn(skill) {
              json.object([
                #("name", json.string(skill.name)),
                #("description", json.string(skill.description)),
              ])
            }),
          ),
        ])
      let groups = model.groups(chosen, person, scope, pass, listed, names)
      case groups {
        Ok(found) -> {
          let listed =
            dict.from_list(
              list.map(candidates, fn(skill) { #(skill.name, skill.version) }),
            )
          use found <- result.try(open_group(
            context,
            scope,
            found,
            waiting,
            listed,
          ))
          case found {
            Some(found) -> group(context, chosen, scope, pass, found, names)
            None -> Ok(Nil)
          }
        }
        Error(Rejection(reason)) -> Error(owner.Skills(reason))
      }
    }
    _, _ -> Ok(Nil)
  }
}

type Group {
  Group(
    target: Source,
    sources: List(Source),
    names: List(String),
    person: String,
    eligible: Bool,
  )
}

fn group(
  context: Context,
  chosen: Context,
  scope: String,
  pass: String,
  group: Group,
  names: List(String),
) -> Result(Nil, owner.Failure) {
  use settings <- result.try(owner.settings(context, scope))
  use <- bool.guard(!settings.curation || !settings.merging, Ok(Nil))
  let Group(target:, sources:, names: group_names, person:, eligible:) = group
  let id = apply.run_id("merge", scope <> ":" <> pass)
  let versions = [target, ..sources]
  let changes = list.map(versions, apply.unwritten)
  use started <- result.try(apply.started(
    context,
    id,
    scope,
    "merge",
    group_names,
    changes,
    settings.model,
  ))
  use <- bool.guard(!started, Ok(Nil))
  use <- bool.lazy_guard(!eligible, fn() {
    apply.propose(context.database, id, changes) |> owner.stored
  })

  let stores = owner.stores(context)
  use read <- result.try(
    list.try_map(versions, fn(source) {
      use files <- result.map(
        skill_version.files(stores, scope, source.name, source.version)
        |> owner.versioned,
      )
      #(source.name, files)
    }),
  )
  let inventory = apply.inventory(names, list.flat_map(read, fn(one) { one.1 }))
  let accepted = {
    use answer <- result.try(model.ask(
      chosen,
      person,
      id,
      model.rewrite_rules,
      request(target.name, read, inventory, settings.target_bytes),
    ))
    skill_curator.judge_merge(
      target.name,
      read,
      answer,
      inventory:,
      target: settings.target_bytes,
    )
  }
  case accepted {
    Error(Rejection(reason)) -> apply.failed(context, id, changes, reason)
    Ok(accepted) ->
      case
        apply.write(
          context,
          id,
          scope,
          target.name,
          target.version,
          sources,
          accepted.files,
          accepted.report,
          person,
        )
      {
        Ok(Nil) -> Ok(Nil)
        Error(apply.Version(failure)) ->
          apply.failed(
            context,
            id,
            changes,
            skill_version.failure_to_string(failure),
          )
        Error(apply.Stored(failure)) -> Error(owner.Stored(failure))
      }
  }
}

fn has_version(run: skill_curator.Run) -> Bool {
  list.any(run.changes, fn(change) { change.after != None })
}

/// Failed merges of the same versions before they are left alone.
const attempts = 3

/// The first group that can still be proposed or merged.
fn open_group(
  context: Context,
  scope: String,
  groups: List(#(String, List(String))),
  waiting: List(skill_curator.Run),
  listed: Dict(String, Int),
) -> Result(Option(Group), owner.Failure) {
  use <- bool.guard(groups == [], Ok(None))
  use runs <- result.try(
    skill_curator.runs(context.database, [scope], 1000) |> owner.stored,
  )
  let merges = list.filter(runs, fn(run) { run.kind == "merge" })
  let manual =
    list.filter(waiting, fn(run) { run.kind == "merge" && !has_version(run) })
  let stores = owner.stores(context)
  list.try_fold(groups, None, fn(found, group) {
    use <- bool.guard(found != None, Ok(found))
    let #(into, others) = group
    let names = [into, ..others]
    use #(target, history) <- result.try(member(stores, scope, into))
    use sources <- result.try(list.try_map(others, member(stores, scope, _)))
    let busy =
      owner.open_change(history)
      || list.any(sources, fn(source) { owner.open_change(source.1) })
    let sources = list.map(sources, fn(source) { source.0 })
    let group = [target, ..sources]
    // Only the versions listed as skills can go to the rewrite model, even
    // if the same name now points to another version or to an agent.
    let changed =
      list.any(group, fn(source) {
        dict.get(listed, source.name) != Ok(source.version)
      })
    use <- bool.guard(busy || changed, Ok(None))
    let versions =
      list.map(group, fn(source) { #(source.name, Some(source.version)) })
    use <- bool.guard(settled(merges, versions), Ok(None))
    case owner.payer(context, scope, history) {
      None -> Ok(None)
      Some(person) -> {
        use eligible <- result.map(
          skill_curator.merge_eligible(context.database, scope, names)
          |> owner.stored,
        )
        case
          !eligible && list.any(manual, fn(run) { before(run) == versions })
        {
          True -> None
          False -> Some(Group(target, sources, names, person, eligible))
        }
      }
    }
  })
}

fn member(
  stores: skill_version.Stores,
  scope: String,
  name: String,
) -> Result(#(Source, registry.History), owner.Failure) {
  use history <- result.try(
    skill_version.history(stores, scope, name) |> owner.versioned,
  )
  use version <- result.map(
    skills.current(history)
    |> option.to_result(owner.Skills(name <> " is not in use")),
  )
  #(Source(name, version), history)
}

fn before(run: skill_curator.Run) -> List(#(String, Option(Int))) {
  list.map(run.changes, fn(change) { #(change.skill, change.before) })
}

/// A person who undid a merge of two of these versions, or a team that
/// rejected it, is not asked again; a merge that keeps failing is not paid for
/// without end.
fn settled(
  merges: List(skill_curator.Run),
  versions: List(#(String, Option(Int))),
) -> Bool {
  let refused =
    list.any(merges, fn(run) {
      let no = run.state == "undone" || run.report.error == Some("rejected")
      no
      && list.length(
        list.filter(before(run), fn(one) { list.contains(versions, one) }),
      )
      >= 2
    })
  let same = fn(run: skill_curator.Run) {
    use <- bool.guard(
      run.state != "failed"
        || run.report.error == Some(skill_curator.stale_merge_basis),
      False,
    )
    let previous = before(run)
    list.length(previous) == list.length(versions)
    && list.all(previous, fn(one) { list.contains(versions, one) })
  }
  refused || list.length(list.filter(merges, same)) >= attempts
}

fn request(
  into: String,
  sources: List(#(String, List(skill_hub.File))),
  inventory: String,
  target: Int,
) -> json.Json {
  json.object([
    #("merge_into", json.string(into)),
    #("target_bytes", json.int(target)),
    #("inventory", json.string(inventory)),
    #(
      "skills",
      json.array(sources, fn(source) {
        json.object([
          #("name", json.string(source.0)),
          #(
            "files",
            model.files_json(
              list.map(source.1, fn(file) { #(file.path, file.text) }),
            ),
          ),
        ])
      }),
    ),
  ])
}
