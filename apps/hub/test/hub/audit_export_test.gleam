//// The export of the action log to the destination of the company, on a real
//// PostgreSQL and a receiver that the test plays.

import audit
import gleam/bool
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/audit_export/sender
import hub/collector
import hub/config
import hub/openapi.{Text}
import hub/support
import pog

fn fresh() -> String {
  "thing." <> int.to_string(int.random(1_000_000_000))
}

fn record(database: pog.Connection, name: String, target: String) -> Nil {
  let assert Ok(Nil) =
    audit.record_action(
      database,
      audit.Action(
        actor: audit.Person("p1"),
        on_behalf_of: Some("p2"),
        name:,
        target:,
        outcome: audit.Done,
        facts: dict.from_list([#("count", audit.Number(3))]),
      ),
    )
  Nil
}

/// A receiver that answers `answer` and hands every body to the test.
fn receiver(
  bodies: Subject(String),
  answer: Result(Nil, collector.SendFailure),
) -> collector.Post {
  fn(body) {
    process.send(bodies, body)
    answer
  }
}

fn received(bodies: Subject(String)) -> List(String) {
  case process.receive(bodies, 0) {
    Ok(body) -> [body, ..received(bodies)]
    Error(Nil) -> []
  }
}

/// Every record of the bodies with this name, as its target.
fn targets(bodies: List(String), name: String) -> List(String) {
  use body <- list.flat_map(bodies)
  let assert Some([resource]) =
    openapi.items(openapi.at(openapi.parse(body), ["resourceLogs"]))
  let assert Some([scope]) = openapi.items(openapi.at(resource, ["scopeLogs"]))
  let assert Some(records) = openapi.items(openapi.at(scope, ["logRecords"]))
  use record <- list.filter_map(records)
  case openapi.at(record, ["body", "stringValue"]) == Text(name) {
    False -> Error(Nil)
    True -> {
      let assert Some(attributes) =
        openapi.items(openapi.at(record, ["attributes"]))
      list.find_map(attributes, fn(attribute) {
        use <- bool.guard(
          openapi.at(attribute, ["key"]) != Text("kumonren.audit.target"),
          Error(Nil),
        )
        let assert Text(target) =
          openapi.at(attribute, ["value", "stringValue"])
        Ok(target)
      })
    }
  }
}

pub fn entries_go_out_once_the_receiver_takes_them_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  // What other tests left goes first.
  assert sender.pass(database, receiver(bodies, Ok(Nil))) == sender.NothingWaits
  let _ = received(bodies)
  let name = fresh()
  record(database, name, "first")
  record(database, name, "second")
  let away = receiver(bodies, Error(collector.Refused(503)))
  assert sender.pass(database, away) == sender.NotTaken(collector.Refused(503))
  assert targets(received(bodies), name) == ["first", "second"]
  // The lease of the failed pass holds them for a minute.
  assert sender.pass(database, receiver(bodies, Ok(Nil))) == sender.NothingWaits
  assert received(bodies) == []
  let assert Ok(Nil) = audit.actions_sent(database, 0)
  assert sender.pass(database, receiver(bodies, Ok(Nil))) == sender.NothingWaits
  assert targets(received(bodies), name) == ["first", "second"]
  assert sender.pass(database, receiver(bodies, Ok(Nil))) == sender.NothingWaits
  assert received(bodies) == []
}

pub fn a_record_carries_who_did_what_test() -> Nil {
  use database <- support.with_database
  let bodies = process.new_subject()
  let take = receiver(bodies, Ok(Nil))
  assert sender.pass(database, take) == sender.NothingWaits
  let _ = received(bodies)
  let name = fresh()
  record(database, name, "thing/1")
  assert sender.pass(database, take) == sender.NothingWaits
  let assert [body] = received(bodies)
  list.each(
    [
      "\"service.name\"",
      "\"kumonren.audit\"",
      "\"body\":{\"stringValue\":\"" <> name <> "\"}",
      "\"kumonren.audit.actor\",\"value\":{\"stringValue\":\"person/p1\"}",
      "\"kumonren.audit.on_behalf_of\",\"value\":{\"stringValue\":\"p2\"}",
      "\"kumonren.audit.outcome\",\"value\":{\"stringValue\":\"done\"}",
      "\"kumonren.audit.fact.count\",\"value\":{\"intValue\":\"3\"}",
    ],
    fn(part) {
      assert string.contains(body, part) as part
    },
  )
}

pub fn the_log_goes_out_only_with_an_address_test() -> Nil {
  let address = "http://collector:4318/v1/logs"
  let read = fn(value) {
    let settings =
      list.append(support.settings(), [#("KUMONREN_AUDIT_URL", value)])
    config.read(support.reader(dict.from_list(settings)))
  }
  let assert Ok(unset) = read("")
  assert unset.audit_url == None
  let assert Ok(set) = read(address)
  assert set.audit_url == Some(address)
  assert read("collector:4318") == Error(config.Invalid("KUMONREN_AUDIT_URL"))
}
