//// A gate that runs apart, against the routes of a real launcher.

import gleam/erlang/process.{type Subject}
import gleam/http.{Post}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import launcher/gate_rules.{Door}
import launcher/rule.{type Rules, Rules}
import mist
import wisp
import wisp/simulate
import wisp/wisp_mist

const token = "gate-only-gate-only-gate-only-00"

/// The launcher knows `a-1` at one address, which may reach two hosts.
fn known(told: Subject(#(rule.Outcome, String, String))) -> Rules {
  Rules(
    caller: fn(address) {
      case address {
        "10.213.0.3" -> Ok("a-1")
        _ -> Error(rule.UnknownCaller)
      }
    },
    way: fn(sandbox, host) {
      case sandbox, host {
        "a-1", "pypi.org" -> rule.Public
        "a-1", "wiki.corp.example" -> rule.Private
        _, _ -> rule.Closed
      }
    },
    told: fn(outcome, sandbox, host) {
      process.send(told, #(outcome, sandbox, host))
    },
  )
}

fn launcher(rules: Rules) -> String {
  let port = process.new_subject()
  let handle = fn(request) {
    let assert ["v1", "gate", ..route] = wisp.path_segments(request)
    gate_rules.answer(request, route, Some(Door(token, rules)))
  }
  let assert Ok(_) =
    wisp_mist.handler(handle, "secret")
    |> mist.new
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, 2000)
  "http://127.0.0.1:" <> int.to_string(number)
}

pub fn the_gate_has_the_rules_of_the_launcher_test() -> Nil {
  let told = process.new_subject()
  let url = launcher(known(told))
  let rules = gate_rules.of_launcher(url, token, fn(_) { Nil })
  assert rules.caller("10.213.0.3") == Ok("a-1")
  assert rules.caller("10.213.0.11") == Error(rule.UnknownCaller)
  assert rules.way("a-1", "pypi.org") == rule.Public
  assert rules.way("a-1", "wiki.corp.example") == rule.Private
  assert rules.way("a-1", "hex.pm") == rule.Closed
  use outcome <- list.each([rule.Refused, rule.Passed, rule.Missed])
  rules.told(outcome, "a-1", "hex.pm:80")
  assert process.receive(told, 1000) == Ok(#(outcome, "a-1", "hex.pm:80"))
}

/// Nobody may get out because the launcher is away or takes another token.
pub fn without_an_answer_every_way_is_closed_test() -> Nil {
  let told = process.new_subject()
  let url = launcher(known(told))
  let log = process.new_subject()
  use #(url, token) <- list.each([
    #(url, "another"),
    #("http://127.0.0.1:1", token),
  ])
  let rules = gate_rules.of_launcher(url, token, process.send(log, _))
  assert rules.caller("10.213.0.3") == Error(rule.UnknownCaller)
  assert rules.way("a-1", "pypi.org") == rule.Closed
  rules.told(rule.Refused, "a-1", "hex.pm")
  assert process.receive(told, 0) == Error(Nil)
  assert process.receive(log, 0) |> result.is_ok
}

pub fn the_routes_are_closed_to_others_test() -> Nil {
  let door = Some(Door(token, known(process.new_subject())))
  let body = json.object([#("address", json.string("10.213.0.3"))])
  let ask = fn(given, door) {
    let request =
      simulate.request(Post, "/v1/gate/caller")
      |> simulate.header("authorization", given)
      |> simulate.json_body(body)
    gate_rules.answer(request, ["caller"], door).status
  }
  assert ask("Bearer " <> token, door) == 200
  assert ask("Bearer ", door) == 401
  assert ask("Bearer other", door) == 401
  // Kubernetes has no gate apart.
  assert ask("Bearer " <> token, None) == 401
}
