import cli/config
import cli/exit
import cli/machine
import cli/machine_action
import cli/machine_command as local
import cli/machine_review
import cli/machine_service
import cli/machine_setup
import cli/workspace_test
import envoy
import gleam/erlang/process
import gleam/list
import gleam/option
import gleam/string
import simplifile as fs

/// A desk whose person answers yes, and what it showed or asked.
fn desk(policy: String, told: process.Subject(String)) -> machine.Desk {
  machine.Desk(
    ask: fn(prompt, _) {
      process.send(told, "asked")
      case string.split_once(prompt, "\nType ") {
        Ok(#(_, tail)) -> local.Answer(<<string.slice(tail, 0, 8):utf8, 10>>)
        Error(Nil) -> local.Answer(<<"yes\n":utf8>>)
      }
    },
    show: fn(_) { Ok(process.send(told, "shown")) },
    open: fn(_) { True },
    policies: [policy],
  )
}

pub fn the_policy_adds_questions_and_never_takes_one_of_the_hub_away_test() -> Nil {
  use root <- workspace_test.project
  let policy = root <> "/policy"
  let assert Ok(Nil) = fs.write(policy, "printf a\n")
  let told = process.new_subject()
  let decide = fn(command, confirm) {
    let outcome =
      machine.decide(desk(policy, told), command, confirm, local.deadline(5000))
    let assert local.Known("Exit status: 0\n" <> _, True) = outcome
    let assert Ok(first) = process.receive(told, 0)
    let _ = process.receive(told, 0)
    first
  }
  assert decide("printf a", False) == "shown"
  assert decide("printf b", False) == "asked"
  assert decide("printf a", True) == "asked"
}

pub fn an_answer_reaches_the_service_through_the_directory_test() -> Nil {
  use root <- workspace_test.project
  let directory = root <> "/review"
  assert machine_review.empty(directory) == Ok(Nil)
  let marker = root <> "/marker"
  let answers = process.new_subject()
  let person = process.spawn_unlinked(fn() { machine_person(directory, []) })
  process.spawn(fn() {
    let deadline = local.deadline(5000)
    process.send(
      answers,
      local.respond("printf ran > '" <> marker <> "'", deadline, fn(prompt) {
        machine_review.ask(directory, prompt, deadline)
      }),
    )
  })
  assert process.receive(answers, 6000)
    == Ok(local.Known("Exit status: 0\n", True))
  process.kill(person)
  assert fs.read(marker) == Ok("ran")
  assert fs.read_directory(directory) == Ok([])
}

/// Answers each question once: a second answer to one the service is removing
/// would stay in the directory.
fn machine_person(directory: String, answered: List(String)) -> Nil {
  let assert Ok(files) = fs.read_directory(directory)
  let new =
    list.filter(files, fn(file) {
      string.ends_with(file, ".question") && !list.contains(answered, file)
    })
  list.each(new, fn(file) {
    let path = directory <> "/" <> file
    let assert Ok(prompt) = fs.read(path)
    let line = case string.split_once(prompt, "\nType ") {
      Ok(#(_, tail)) -> string.slice(tail, 0, 8) <> "\n"
      Error(Nil) -> "yes\n"
    }
    let answer = string.replace(path, ".question", ".answer")
    let assert Ok(Nil) = fs.write(answer <> ".new", line)
    let assert Ok(Nil) = fs.rename(answer <> ".new", answer)
  })
  process.sleep(20)
  machine_person(directory, list.append(answered, new))
}

pub fn review_ends_with_its_terminal_test() -> Nil {
  use root <- workspace_test.project
  let answers = process.new_subject()
  process.send(answers, local.NoAnswer)
  let show = fn(_) { Ok(Nil) }
  let assert exit.Refused =
    machine_review.review(root <> "/none", answers, show)
  Nil
}

pub fn an_expired_question_makes_room_for_the_next_one_test() -> Nil {
  use root <- workspace_test.project
  let answers = process.new_subject()
  let shown = process.new_subject()
  let ask = fn(name) {
    fs.write(root <> "/" <> name <> ".question", name <> "?")
  }
  assert ask("first") == Ok(Nil)
  let person =
    process.spawn_unlinked(fn() {
      let own = process.new_subject()
      process.send(answers, own)
      machine_review.review(root, own, fn(text) {
        Ok(process.send(shown, text))
      })
    })
  let assert Ok(_) = process.receive(answers, 1000)
  assert process.receive(shown, 1000) == Ok("first?")
  // The service gave up on it. Nobody typed anything.
  let assert Ok(Nil) = fs.delete(root <> "/first.question")
  assert ask("second") == Ok(Nil)
  assert process.receive(shown, 3000) == Ok("second?")
  process.kill(person)
}

pub fn the_service_tells_when_the_hub_took_its_credential_test() -> Nil {
  use root <- workspace_test.project
  let desk = machine_service.desk(root)
  let there = fn() { fs.is_file(machine_setup.connected(root)) }
  assert there() == Ok(False)
  assert desk.open(0)
  assert there() == Ok(True)
  assert desk.open(0)
}

pub fn nobody_at_review_means_no_test() -> Nil {
  use root <- workspace_test.project
  let directory = root <> "/review"
  assert machine_review.empty(directory) == Ok(Nil)
  assert machine_review.ask(directory, "?", local.deadline(300))
    == local.NoAnswer
  assert fs.read_directory(directory) == Ok([])
}

pub fn only_the_package_installs_a_service_test() -> Nil {
  envoy.unset("KUMONREN_PROGRAM")
  let assert exit.Usage =
    machine_service.run(machine_action.Install("https://hub.example"))
  let assert exit.Usage =
    machine_service.run(machine_action.Install("http://hub.example"))
  assert config.program() == option.None
}
