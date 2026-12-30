//// Example skill, agent and proposal data for tests.

import gleam/option.{None}
import gleam/time/timestamp
import skill_hub/domain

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
