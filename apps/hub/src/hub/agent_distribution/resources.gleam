//// A plan uses no writer until its approval has been checked. Each stage
//// rechecks its domain's ownership and version under the normal write locks.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/agent_distribution/manifest.{type Entry, Cron, Mcp, Package, Text}
import hub/agent_distribution/schedules
import hub/agent_distribution/servers
import hub/agent_distribution/skills
import instructions
import pog
import skill_hub

pub type Refusal {
  Instructions(instructions.Refusal)
  InstructionConflict
  Schedule(schedules.Refusal)
  Server(servers.Refusal)
  Skill(skills.Refusal)
}

pub fn check(
  database: pog.Connection,
  owner: String,
  entry: Entry,
  previous: Option(String),
  now: Int,
) -> Result(Nil, Refusal) {
  case entry.content {
    Text(_) -> {
      use expected <- result.try(number(previous))
      use current <- result.try(
        instructions.current_number(database, person: owner)
        |> result.map_error(Instructions),
      )
      case current == expected {
        True -> Ok(Nil)
        False -> Error(InstructionConflict)
      }
    }
    Package(..) ->
      skills.check(database, owner, entry.name, previous)
      |> result.map_error(Skill)
    Cron(prompt, cron, zone) ->
      schedules.check(
        database,
        owner,
        entry.name,
        prompt,
        cron,
        zone,
        previous,
        now,
      )
      |> result.map_error(Schedule)
    Mcp(server) ->
      servers.check(database, owner, server, previous)
      |> result.map_error(Server)
  }
}

pub fn stage(
  transaction: pog.Connection,
  owner: String,
  entry: Entry,
  previous: Option(String),
  url: String,
  commit: String,
  archive: String,
  now: Int,
) -> Result(String, Refusal) {
  case entry.content {
    Text(text) -> {
      use seen <- result.try(number(previous))
      instructions.write_reviewed(transaction, person: owner, text:, seen:)
      |> result.map(int.to_string)
      |> result.map_error(Instructions)
    }
    Package(path, package) -> {
      let source = skill_hub.git_source(url:, commit:, path:, sha256: archive)
      skills.stage(transaction, owner, entry.name, previous, package, source)
      |> result.map_error(Skill)
    }
    Cron(prompt, cron, zone) ->
      schedules.stage(
        transaction,
        owner,
        entry.name,
        prompt,
        cron,
        zone,
        previous,
        now,
      )
      |> result.map_error(Schedule)
    Mcp(server) ->
      servers.stage(transaction, owner, server, previous)
      |> result.map_error(Server)
  }
}

fn number(previous: Option(String)) -> Result(Int, Refusal) {
  case previous {
    None -> Ok(0)
    Some(locator) ->
      int.parse(locator) |> result.replace_error(InstructionConflict)
  }
}

pub fn message(refusal: Refusal) -> String {
  case refusal {
    InstructionConflict | Instructions(instructions.Changed) ->
      "the person has instructions outside the last installed version"
    Instructions(instructions.TooLong) | Instructions(instructions.NotText) ->
      "instructions must be short plain text"
    Instructions(instructions.Unavailable)
    | Instructions(instructions.Failed(_)) -> "instructions are unavailable"
    Schedule(refusal) -> schedules.message(refusal)
    Server(refusal) -> servers.message(refusal)
    Skill(refusal) -> skills.message(refusal)
  }
}
