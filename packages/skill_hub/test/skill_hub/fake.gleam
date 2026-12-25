//// A good skill and fake stores for handler tests. Every function that a test
//// does not replace fails with a defect, so an unexpected call is visible in
//// the result.

import gleam/option.{None}
import gleam/time/timestamp
import registry
import skill_hub
import skill_hub/bundle
import skill_hub/domain
import skill_hub/ports

pub const instructions =
  "---
name: month-report
description: Makes the report of a month from its tables.
---
# Steps

Read `tables/rates.csv` first.
"

pub fn files() -> List(domain.File) {
  [
    domain.File("SKILL.md", instructions),
    domain.File("tables/rates.csv", "currency,rate\neur,1\n"),
  ]
}

pub fn stored(files: List(domain.File)) -> domain.Stored {
  domain.Stored(version: 2, sha256: "abc", text: bundle.encode(files))
}

pub const card =
  domain.Card(
    name: "month-report",
    description: "Makes the report of a month from its tables.",
    agent: False,
  )

/// An agent with two MCP servers and two skills.
pub const agent =
  "---
name: on-call
description: Looks into an alert.
tools: [sandbox, monitoring/*, jira/create_issue]
skills:
  - team/ops/incident
  - company/tone
---
Look at the alert first.
"

pub const key =
  domain.Key(
    scopes: ["team/finance"],
    scope: "team/finance",
    name: "month-report",
  )

pub const unused = registry.Failed(detail: "the store must not be called")

pub fn unreachable() -> skill_hub.Store {
  ports.Store(
    offered: domain.Offered([], []),
    import_package: fn(_) { Error(unused) },
    list_imports: fn(_) { Error(unused) },
    origin: fn(_, _) { Error(unused) },
    save_draft: fn(_, _) { Error(unused) },
    change_state: fn(_, _) { Error(unused) },
    read_version: fn(_, _) { Error(unused) },
    read_label: fn(_, _) { Error(unused) },
    keep_card: fn(_, _) { Error(unused) },
    find_cards: fn(_) { Error(unused) },
    owned: fn(_) { Error(unused) },
    last_access: fn(_, _) { Error(unused) },
    add_access: fn(_, _) { Error(unused) },
    list_access: fn(_) { Error(unused) },
    current_shares: fn() { Error(unused) },
    limit_shares: fn(_, _) { Error(unused) },
    list_shared: fn(_) { Error(unused) },
    list_label: fn(_, _, _) { Error(unused) },
    shown: fn(_, _) { Error(unused) },
    add_proposal: fn(_) { Error(unused) },
    list_proposals: fn(_, _) { Error(unused) },
    find_proposal: fn(_, _, _) { Error(unused) },
    decide_proposal: fn(_) { Error(domain.Refused(unused)) },
  )
}

/// A proposal that waits, from a team that uses the skill.
pub fn proposal(sha256: String) -> domain.Proposal {
  domain.Proposal(
    id: "p1",
    scope: "team/finance",
    name: "month-report",
    from: "team/sales",
    base: 3,
    sha256:,
    note: "Adds the rates of May.",
    proposed_by: "eve",
    proposed_at: timestamp.from_unix_seconds(0),
    decided: None,
  )
}
