//// Personal cron schedules for a reviewed agent distribution.

import gleam/option.{type Option}
import pog
import triggers

pub type Refusal =
  triggers.DistributionRefusal

pub fn check(
  database: pog.Connection,
  person: String,
  name: String,
  prompt: String,
  expression: String,
  zone: String,
  previous: Option(String),
  now: Int,
) -> Result(Nil, Refusal) {
  triggers.check_distribution_cron(
    database,
    person,
    name,
    prompt,
    expression,
    zone,
    previous,
    now,
  )
}

pub const capacity = triggers.distribution_capacity

pub const removed = triggers.distribution_cron_removed

pub fn stage(
  database: pog.Connection,
  person: String,
  name: String,
  prompt: String,
  expression: String,
  zone: String,
  previous: Option(String),
  now: Int,
) -> Result(String, Refusal) {
  triggers.stage_distribution_cron(
    database,
    person,
    name,
    prompt,
    expression,
    zone,
    previous,
    now,
  )
}

pub fn message(refusal: Refusal) -> String {
  triggers.distribution_message(refusal)
}
