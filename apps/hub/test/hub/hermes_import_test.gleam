//// The import of an export of Hermes on a real database: what of its sessions
//// and of its profile arrives for one person, what is reported as left out,
//// that imported jobs are paused and that a repeat changes nothing.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/platform_import/hermes
import hub/platform_import/hermes_jobs
import hub/platform_import/report.{type Report, LeftOut, Moved, Present}
import hub/platform_import/run as platform_import
import hub/skill_packages
import hub/support
import instructions
import memory
import people
import pog
import skill_hub
import triggers

fn import_bytes(database: pog.Connection, bytes: BitArray) -> Report {
  import_for(database, people.local_user.id, bytes)
}

fn import_for(
  database: pog.Connection,
  person: String,
  bytes: BitArray,
) -> Report {
  let assert Ok(export) = hermes.read(bytes)
  let assert Ok(done) =
    hermes.import_export(database, person, export, Some(support.model))
  done
}

fn fates(done: Report, section: report.Section) -> List(report.Fate) {
  list.filter_map(done.entries, fn(entry) {
    case entry.section == section {
      True -> Ok(entry.fate)
      False -> Error(Nil)
    }
  })
}

fn row(id: Int, role: String, content: Json, seen: Bool) -> Json {
  json.object([
    #("id", json.int(id)),
    #("session_id", json.string("s")),
    #("role", json.string(role)),
    #("content", content),
    #("timestamp", json.float(1_740_823_200.5)),
    #(
      "active",
      json.int(case seen {
        True -> 1
        False -> 0
      }),
    ),
    #("compacted", json.int(0)),
  ])
}

fn said(text: String) -> Json {
  json.string(text)
}

fn session(id: String) -> String {
  json.object([
    #("id", json.string(id)),
    #("title", json.string("Printer")),
    #("source", json.string("cli")),
    #(
      "messages",
      json.preprocessed_array([
        row(1, "user", said("Where is the printer?"), True),
        row(2, "assistant", json.null(), True),
        row(3, "tool", said("secret of a tool"), True),
        row(4, "assistant", said("On the second floor."), True),
        row(5, "user", said("A question that was taken back"), False),
        row(
          6,
          "user",
          json.preprocessed_array([
            json.object([
              #("type", json.string("text")),
              #("text", json.string("And the toner?")),
            ]),
          ]),
          True,
        ),
        row(7, "assistant", said("In the cupboard."), True),
        row(8, "user", said("Never answered"), True),
      ]),
    ),
  ])
  |> json.to_string
}

pub fn the_turns_of_a_session_arrive_once_test() -> Nil {
  use database <- support.with_database
  let id = skill_packages.fresh()
  let bytes = <<session(id):utf8, "\n":utf8>>
  let done = import_bytes(database, bytes)
  assert fates(done, report.Conversations) == [Moved]
  assert fates(done, report.Messages)
    == [Moved, Moved, LeftOut("it has no answer")]
  let again = import_bytes(database, bytes)
  assert fates(again, report.Conversations) == [Present]
  assert list.take(fates(again, report.Messages), 2) == [Present, Present]
}

pub fn a_profile_gives_its_own_skills_and_its_memory_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Ann").id
  let own = skill_packages.fresh()
  let theirs = skill_packages.fresh()
  let noted = "The office printer is on floor " <> own
  let archive =
    skill_packages.tar_gz([
      skill_packages.item(
        "default/skills/.bundled_manifest",
        theirs <> ":0123456789abcdef\n",
      ),
      skill_packages.item(
        "default/skills/office/" <> own <> "/SKILL.md",
        skill_packages.instructions(own),
      ),
      skill_packages.item(
        "default/skills/office/" <> own <> "/run.sh",
        "echo hi\n",
      ),
      skill_packages.item(
        "default/skills/notes/" <> theirs <> "/SKILL.md",
        skill_packages.instructions(theirs),
      ),
      skill_packages.item(
        "default/memories/MEMORY.md",
        noted <> "\n§\nPrefers tea " <> own,
      ),
      skill_packages.item("default/SOUL.md", "Be brief."),
      skill_packages.item("default/config.yaml", "model: secret"),
    ])
  let done = import_for(database, person, archive)
  assert fates(done, report.Skills) == [Moved]
  assert fates(done, report.MemoryRecords) == [Moved, Moved]
  let notes = string.join(done.notes, "\n")
  assert string.contains(notes, "run.sh\" was not taken: script")
  assert string.contains(notes, "1 skills that come with Hermes")
  assert string.contains(notes, "settings of config.yaml were not taken: model")
  assert !string.contains(notes, "secret")
  assert fates(done, report.Instructions) == [Moved]
  let scope = "personal/" <> person
  let assert Ok(found) =
    skill_hub.inspect(
      skill_hub.postgres(database),
      scopes: [scope],
      scope:,
      name: own,
      version: 1,
    )
  assert list.map(found.files, fn(file) { file.path }) == ["SKILL.md"]
  let assert Ok(records) = memory.records(memory.postgres(database), person:)
  assert list.any(records, fn(record) { record.text == noted })
  let again = import_for(database, person, archive)
  assert fates(again, report.Skills) == [Present]
  assert fates(again, report.MemoryRecords) == [Present, Present]
  assert fates(again, report.Instructions) == [Present]
}

/// One job of `cron/jobs.json`, with what a test says of it beyond a schedule.
fn job(
  id: String,
  schedule: List(#(String, Json)),
  more: List(#(String, Json)),
) -> Json {
  let named = case list.key_find(more, "name") {
    Ok(_) -> []
    Error(Nil) -> [#("name", json.string(id))]
  }
  let prompt = case list.key_find(more, "prompt") {
    Ok(_) -> []
    Error(Nil) -> [#("prompt", json.string("Do " <> id))]
  }
  json.object(
    list.flatten([
      [#("id", json.string(id)), #("schedule", json.object(schedule))],
      named,
      prompt,
      more,
    ]),
  )
}

fn cron(expression: String) -> List(#(String, Json)) {
  [#("kind", json.string("cron")), #("expr", json.string(expression))]
}

fn every(minutes: Int) -> List(#(String, Json)) {
  [#("kind", json.string("interval")), #("minutes", json.int(minutes))]
}

fn once(at: String) -> List(#(String, Json)) {
  [#("kind", json.string("once")), #("run_at", json.string(at))]
}

fn jobs_file(jobs: List(Json)) -> String {
  json.object([#("jobs", json.preprocessed_array(jobs))]) |> json.to_string
}

fn profile(files: List(#(String, String))) -> BitArray {
  list.map(files, fn(file) { skill_packages.item("work/" <> file.0, file.1) })
  |> skill_packages.tar_gz
}

fn of_person(
  database: pog.Connection,
  person: String,
) -> List(triggers.Trigger) {
  let assert Ok(found) = triggers.of_person(database, person)
  list.sort(found, fn(a, b) { string.compare(a.name, b.name) })
}

pub fn the_jobs_of_a_profile_arrive_paused_and_once_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Bea").id
  let daily =
    job("a", cron("30 8 * * 1-5"), [
      #("deliver", json.string("telegram")),
      #("skills", json.array(["brief"], json.string)),
    ])
  let archive =
    profile([
      #(
        "cron/jobs.json",
        jobs_file([
          daily,
          job("b", every(120), [
            #("timezone", json.string("Asia/Tokyo")),
            #("enabled_toolsets", json.array(["web"], json.string)),
            // Hermes fills the list in itself, and it limits the job as well.
            #("enabled_toolsets_defaulted", json.bool(True)),
            #("workdir", json.string("/home/me/secret")),
          ]),
          job("c", once("2099-01-01T09:00:00+00:00"), []),
          job("d", once("2001-01-01T09:00:00+00:00"), []),
          job("e", cron("0 9 1 * 1"), []),
          job("f", every(60), [
            #("no_agent", json.bool(True)),
            #("script", json.string("watch.py")),
          ]),
          job("g", every(60), [#("script", json.string("watch.py"))]),
          job("h", every(60), [#("state", json.string("completed"))]),
          job("i", every(60), [
            #("repeat", json.object([#("times", json.int(3))])),
          ]),
          json.object([#("id", json.string("broken"))]),
        ]),
      ),
      #("config.yaml", "timezone: \"Europe/Moscow\" # home\n  nested: 1\n"),
      #("scripts/watch.py", "print(1)\n"),
    ])
  let done = import_for(database, person, archive)
  let assert [Moved, Moved, Moved, ..left] = fates(done, report.Schedules)
  assert left
    == [
      LeftOut("its time has passed"),
      LeftOut(
        "it names a day of the month and a day of the week: Hermes starts on "
        <> "either, a schedule here only when both match",
      ),
      LeftOut("it runs a script without a model, and scripts are not taken"),
      LeftOut("its prompt needs the output of a script, which is not taken"),
      LeftOut("it has ended"),
      LeftOut("it runs a set number of times, which a schedule here cannot do"),
      LeftOut("it cannot be read"),
    ]
  let notes = string.join(done.notes, "\n")
  assert string.contains(notes, "scripts/watch.py\" was not taken: script")
  assert string.contains(notes, "imported jobs are paused")
  let assert [a, b, c] = of_person(database, person)
  assert a.paused && b.paused && c.paused
  assert triggers.expression(a.plan) == Some(#("30 8 * * 1-5", "Europe/Moscow"))
  assert a.prompt == "Do a\n\nUse these skills: brief."
  assert a.report == triggers.chat_if_news
  assert triggers.expression(b.plan) == Some(#("0 */2 * * *", "UTC"))
  assert string.contains(notes, "enabled_toolsets; here it is not limited")
  assert !string.contains(notes, "secret")
  assert b.report == triggers.kept
  assert triggers.expression(c.plan) == None

  // A job that the person let go on stays so, and a removed one stays away.
  let assert Ok(Nil) =
    triggers.resume(database, person_id: person, id: a.id, now: 0)
  let assert Ok(True) = triggers.remove(database, person_id: person, id: b.id)
  let again = import_for(database, person, archive)
  assert list.take(fates(again, report.Schedules), 3)
    == [Present, Present, Present]
  let assert [a, c] = of_person(database, person)
  assert !a.paused && c.paused
}

pub fn soul_becomes_instructions_only_where_there_are_none_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Cem").id
  let soul = fn(text) {
    import_for(database, person, profile([#("SOUL.md", text)]))
    |> fates(report.Instructions)
  }
  // The older text that Hermes itself wrote there.
  let starter =
    "You are Hermes Agent, an intelligent AI assistant created by Nous "
    <> "Research. You are helpful, knowledgeable, and direct. You assist users "
    <> "with a wide range of tasks including answering questions, writing and "
    <> "editing code, analyzing information, creative work, and executing "
    <> "actions via your tools. You communicate clearly, admit uncertainty "
    <> "when appropriate, and prioritize being genuinely useful over being "
    <> "verbose unless otherwise directed below. Be targeted and efficient in "
    <> "your exploration and investigations."
  assert soul(" \n") == [LeftOut("it is empty")]
  let assert [LeftOut(_)] = soul(string.repeat("x", 4001))
  assert soul(starter <> "\r\n")
    == [LeftOut("it is the text that Hermes starts with")]
  assert soul("Be brief.\n") == [Moved]
  assert soul("Be brief.\n") == [Present]
  assert soul("Be long.")
    == [LeftOut("the person has written instructions of their own")]
  let assert Ok([current]) = instructions.recent(database, person:)
  assert current.text == "Be brief."
}

pub fn an_interval_keeps_the_times_that_it_counted_from_test() -> Nil {
  let from = fn(time) { [#("next_run_at", json.string(time))] }
  let file =
    jobs_file([
      job("a", every(1440), from("2026-12-28T09:05:00+03:00")),
      job("b", every(480), from("2026-12-28T09:05:00+03:00")),
      job("c", every(15), from("2026-12-28T09:20:00+03:00")),
      job("d", every(60), [
        #("last_run_at", json.string("2026-12-28T09:40:11.5+03:00")),
      ]),
      // The zone of a job does not move an interval.
      job("e", every(1440), [
        #("timezone", json.string("Asia/Tokyo")),
        ..from("2026-12-28T09:05:00+03:00")
      ]),
    ])
  let assert Ok(read) = hermes_jobs.read(file, zone: "Europe/Moscow")
  let expressions =
    list.map(read, fn(one) {
      let assert Ok(planned) = one.planned
      triggers.expression(planned.plan)
    })
  assert expressions
    == list.map(
      [
        "5 6 * * *", "5 6,14,22 * * *", "5,20,35,50 * * * *", "40 * * * *",
        "5 6 * * *",
      ],
      fn(expression) { Some(#(expression, "UTC")) },
    )
}

pub fn a_job_is_read_as_hermes_writes_it_test() -> Nil {
  let file =
    jobs_file([
      job("a", cron("0\t9 * jan mon-fri"), [
        #("name", json.string("two\r\nlines")),
      ]),
      job("b", cron("0 9 * * 7"), [
        #("repeat", json.object([#("times", json.int(0))])),
      ]),
      job("c", every(60), [#("timezone", json.string("\u{0000}"))]),
    ])
  let assert Ok([a, b, c]) = hermes_jobs.read(file, zone: "UTC")
  let assert Ok(first) = a.planned
  let assert Ok(second) = b.planned
  assert triggers.expression(first.plan) == Some(#("0 9 * JAN MON-FRI", "UTC"))
  assert triggers.expression(second.plan) == Some(#("0 9 * * 0", "UTC"))
  assert c.planned
    == Error(hermes_jobs.Skipped("its time zone is not known here"))
  assert a.name == "two lines"
}

pub fn a_profile_named_scripts_is_read_and_links_are_named_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Dee").id
  let archive =
    skill_packages.tar_gz([
      skill_packages.item("scripts/SOUL.md", "Be kind."),
      skill_packages.Item("scripts/cron/jobs.json", <<"/elsewhere":utf8>>, True),
      skill_packages.item("scripts/scripts/a.py", "print(1)"),
    ])
  let done = import_for(database, person, archive)
  assert fates(done, report.Instructions) == [Moved]
  let notes = string.join(done.notes, "\n")
  assert string.contains(notes, "cron/jobs.json\" was not taken: link")
  assert string.contains(notes, "\"scripts/a.py\" was not taken: script")
}

pub fn a_schedule_of_minutes_becomes_one_only_where_the_clock_has_it_test() -> Nil {
  let file =
    jobs_file([
      job("a", every(1), []),
      job("b", every(15), []),
      job("c", every(60), []),
      job("d", every(1440), []),
      job("e", every(7), []),
      job("f", every(90), []),
      job("g", cron("0 9 * * * 30"), []),
    ])
  let assert Ok(read) = hermes_jobs.read(file, zone: "UTC")
  let expressions =
    list.map(read, fn(one) {
      case one.planned {
        Ok(planned) -> triggers.expression(planned.plan)
        Error(_) -> None
      }
    })
  assert expressions
    == [
      Some(#("* * * * *", "UTC")),
      Some(#("*/15 * * * *", "UTC")),
      Some(#("0 * * * *", "UTC")),
      Some(#("0 0 * * *", "UTC")),
      None,
      None,
      None,
    ]
  assert hermes_jobs.read("[]", zone: "UTC") == Error(hermes_jobs.NoList)
}

pub fn what_is_no_export_and_who_is_nobody_import_nothing_test() -> Nil {
  use database <- support.with_database
  assert hermes.read(<<"{\"id\":1}":utf8>>)
    == Error(platform_import.BadExport("line 1 is not a session"))
  let assert Error(platform_import.BadExport(_)) =
    hermes.read(<<0x1f, 0x8b, 0, 1, 2>>)
  let assert Error(platform_import.BadExport(_)) = hermes.read(<<0xff, 0xfe>>)
  let assert Ok(export) = hermes.read(<<session("a"):utf8>>)
  assert hermes.import_export(database, "nobody", export, Some(support.model))
    == Error(platform_import.UnknownPerson("nobody"))
  assert hermes.import_export(database, people.local_user.id, export, None)
    == Error(platform_import.ModelNotSet)
}
