//// What makes a text an agent, without a database.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import skill_hub
import skill_hub/agent
import skill_hub/bundle
import skill_hub/check
import skill_hub/domain.{
  type Problem, BesideAgent, FieldInvalid, FieldMissing, FieldUnknown, File,
  Finding, InstructionsTooLong, NoInstructions, OtherName, ToolUnknown,
}
import skill_hub/fake

fn problems(fields: String) -> List(Problem) {
  let text =
    "---\nname: on-call\ndescription: a\n" <> fields <> "\n---\nDo it.\n"
  case agent.read(text) {
    Ok(_) -> []
    Error(problems) -> problems
  }
}

pub fn an_agent_names_its_tools_and_skills_test() -> Nil {
  assert agent.read(fake.agent)
    == Ok(#(
      domain.Card(
        name: "on-call",
        description: "Looks into an alert.",
        agent: True,
      ),
      domain.Agent(
        tools: ["sandbox", "monitoring/*", "jira/create_issue"],
        skills: ["team/ops/incident", "company/tone"],
        hosts: None,
        image: None,
        size: None,
        delegation: skill_hub.automatic,
        instructions: "Look at the alert first.",
      ),
    ))
}

pub fn an_agent_that_names_nothing_has_nothing_test() -> Nil {
  let assert Ok(#(_, found)) =
    agent.read("---\nname: on-call\ndescription: a\n---\nDo it.\n")
  assert #(found.tools, found.skills) == #([], [])
}

pub fn a_tool_that_the_hub_does_not_have_is_named_test() -> Nil {
  assert problems("tools: [bash, send, Sandbox]")
    == [ToolUnknown("bash"), ToolUnknown("Sandbox")]
}

pub fn a_wrong_entry_is_refused_test() -> Nil {
  assert problems("tools: []") == []
  list.each(
    [
      "jira", "\"\"", "[/a]", "[jira/]", "[jira/a/b]", "[Jira/a]", "[jira/a b]",
      "[jira/a*]", "[7]", "[send, send]",
    ],
    fn(value) {
      assert problems("tools: " <> value) == [FieldInvalid("tools")]
    },
  )
  list.each(
    [
      "tone", "[tone]", "[company/a/b]", "[ops/tone]", "[team/tone]",
      "[team//tone]", "[company/Tone]", "[\"team/a b/tone\"]",
    ],
    fn(value) {
      assert problems("skills: " <> value) == [FieldInvalid("skills")]
    },
  )
}

pub fn a_long_list_is_refused_test() -> Nil {
  let tools = fn(count) {
    int.range(from: 0, to: count, with: [], run: fn(tools, number) {
      ["jira/t" <> int.to_string(number), ..tools]
    })
    |> string.join(", ")
  }
  assert problems("tools: [" <> tools(50) <> "]") == []
  assert problems("tools: [" <> tools(51) <> "]") == [FieldInvalid("tools")]
}

pub fn an_agent_may_narrow_the_hosts_of_its_sandbox_test() -> Nil {
  let hosts = fn(field) {
    let assert Ok(#(_, found)) =
      agent.read(
        "---\nname: on-call\ndescription: a\n" <> field <> "---\nDo it.\n",
      )
    found.hosts
  }
  assert hosts("") == None
  assert hosts("hosts: []\n") == Some([])
  assert hosts("hosts: [pypi.org]\n") == Some(["pypi.org"])
  assert hosts("hosts: [a.org:80, \"*.b.org:8443\"]\n")
    == Some(["a.org:80", "*.b.org:8443"])
  // Whether a host may be private is for the operator's rule to say.
  list.each(
    [
      "[\"*\"]",
      "[10.0.0.1]",
      "[\"a.org,b.org\"]",
      "[a.org:443]",
      "[\"private:wiki.a.org\"]",
      "pypi.org",
    ],
    fn(value) {
      assert problems("hosts: " <> value) == [FieldInvalid("hosts")]
    },
  )
}

pub fn a_field_that_means_nothing_is_refused_test() -> Nil {
  assert problems("model: large") == [FieldUnknown("model")]
  assert problems("allowed-tools: Bash") == [FieldUnknown("allowed-tools")]
}

pub fn everything_that_is_wrong_is_named_at_once_test() -> Nil {
  let long = string.repeat("a", 32_001)
  assert agent.read(
      "---\nname: on-call\nmodel: a\ntools: [bash]\nskills: a\n---\n" <> long,
    )
    == Error([
      FieldMissing("description"),
      FieldUnknown("model"),
      InstructionsTooLong(32_000),
      ToolUnknown("bash"),
      FieldInvalid("skills"),
    ])
}

const offered = domain.Offered(images: ["data"], sizes: ["large"])

fn checked(
  files: List(domain.File),
) -> Result(domain.Card, List(domain.Finding)) {
  check.text("on-call", bundle.encode(files), offered)
}

pub fn the_file_decides_whether_it_is_an_agent_test() -> Nil {
  let assert Ok(card) = checked([File("AGENT.md", fake.agent)])
  assert card.agent
  // Beside a skill it is one of its files.
  let skill = "---\nname: on-call\ndescription: a\n---\nDo it.\n"
  let assert Ok(card) =
    checked([File("SKILL.md", skill), File("AGENT.md", fake.agent)])
  assert !card.agent
}

pub fn an_agent_is_one_file_with_the_name_of_its_record_test() -> Nil {
  assert checked([File("AGENT.md", fake.agent), File("docs/a.md", "a")])
    == Error([Finding("docs/a.md", BesideAgent)])
  let other = string.replace(fake.agent, "on-call", "standby")
  assert checked([File("AGENT.md", other)])
    == Error([Finding("AGENT.md", OtherName("standby"))])
}

pub fn an_agent_needs_an_instruction_test() -> Nil {
  assert agent.read("---\nname: on-call\ndescription: a\n---\n \n")
    == Error([NoInstructions])
}

pub fn the_longest_scope_and_name_fit_test() -> Nil {
  let skill = fn(owner) {
    "team/" <> string.repeat("t", owner) <> "/" <> string.repeat("s", 64)
  }
  assert problems("skills: [" <> skill(63) <> "]") == []
  assert problems("skills: [" <> skill(200) <> "]") == [FieldInvalid("skills")]
}

pub fn only_the_file_of_an_agent_is_read_as_one_test() -> Nil {
  let assert Ok(#(_, agent)) = agent.read(fake.agent)
  assert skill_hub.agent([skill_hub.File("AGENT.md", fake.agent)])
    == Some(agent)
  assert skill_hub.agent([skill_hub.File("SKILL.md", fake.agent)]) == None
  assert skill_hub.agent([skill_hub.File("AGENT.md", "No fields.")]) == None
  assert skill_hub.agent([]) == None
}

/// What was published goes on without a tool that the hub has no longer, and
/// with nothing else amiss.
pub fn a_published_agent_works_without_a_tool_that_is_gone_test() -> Nil {
  let with = fn(fields) {
    let text = "---\nname: a\ndescription: a\n" <> fields <> "\n---\nDo it.\n"
    [skill_hub.File("AGENT.md", text)]
  }
  let files = with("tools: [send, gone, atlas/read, recall]")
  let assert Some(found) = skill_hub.agent(files)
  assert found.tools == ["send", "atlas/read", "recall"]
  assert skill_hub.findings("a", files)
    == [skill_hub.Finding("AGENT.md", "tool_unknown", "gone")]
  let assert Some(found) = skill_hub.agent(with("tools: [gone]"))
  assert found.tools == []
  use fields <- list.each([
    "tools: [send, a/b/c]", "tools: [7]", "tools: [send, send]",
    "tools: [gone]\nhosts: [\"?\"]", "tools: [gone]\nimage: [data]",
    "tools: [gone]\nright: all",
  ])
  assert skill_hub.agent(with(fields)) == None
}

pub fn a_written_agent_can_request_ask_agent_without_other_tools_test() -> Nil {
  let assert Some(found) =
    skill_hub.agent([
      skill_hub.File(
        "AGENT.md",
        "---\nname: guide\ndescription: a\ntools: [ask_agent]\n---\nAsk.\n",
      ),
    ])
  assert found.tools == ["ask_agent"]
}

pub fn an_agent_can_name_the_tool_that_splits_work_test() -> Nil {
  assert problems("tools: [split_task]") == []
}

fn with_delegation(mode: String) -> List(skill_hub.File) {
  let text =
    "---\nname: on-call\ndescription: a\ntools: [send]\ndelegation: "
    <> mode
    <> "\n---\nDo it.\n"
  [skill_hub.File("AGENT.md", text)]
}

pub fn delegation_does_not_grant_split_task_test() -> Nil {
  let modes = [
    #("disabled", skill_hub.disabled),
    #("auto", skill_hub.automatic),
    #("prefer", skill_hub.prefer),
    #("orchestrator", skill_hub.orchestrator),
  ]
  list.each(modes, fn(mode) {
    let assert Some(found) = skill_hub.agent(with_delegation(mode.0))
    assert #(found.delegation, found.tools) == #(mode.1, ["send"])
  })
}

pub fn disabling_delegation_preserves_the_named_tools_test() -> Nil {
  let assert Ok(#(_, found)) =
    agent.read(
      "---\nname: a\ndescription: a\ntools: [split_task]\ndelegation: disabled\n---\nDo it.\n",
    )
  assert #(found.delegation, found.tools)
    == #(skill_hub.disabled, ["split_task"])
}

pub fn an_invalid_delegation_is_refused_test() -> Nil {
  list.each(["always", "AUTO", "\"\"", "null", "true", "[prefer]"], fn(mode) {
    assert skill_hub.findings("on-call", with_delegation(mode))
      == [skill_hub.Finding("AGENT.md", "field_invalid", "delegation")]
  })
}

fn agent_file(fields: String) -> List(domain.File) {
  let text =
    "---\nname: on-call\ndescription: a\n" <> fields <> "\n---\nDo it.\n"
  [File("AGENT.md", text)]
}

pub fn an_agent_may_name_an_image_and_a_size_of_the_operator_test() -> Nil {
  let assert Ok(_) = checked(agent_file("image: data\nsize: large"))
  let assert Some(found) =
    skill_hub.agent([
      skill_hub.File(
        "AGENT.md",
        "---\nname: a\ndescription: a\nimage: data\n---\nDo it.\n",
      ),
    ])
  assert #(found.image, found.size) == #(Some("data"), None)
}

pub fn a_name_that_is_not_offered_stops_the_check_test() -> Nil {
  assert checked(agent_file("image: ops\nsize: huge"))
    == Error([
      Finding("AGENT.md", domain.ImageUnknown("ops")),
      Finding("AGENT.md", domain.SizeUnknown("huge")),
    ])
  // Beside whatever else is wrong.
  assert checked(agent_file("image: ops\ntools: [bash]"))
    == Error([
      Finding("AGENT.md", ToolUnknown("bash")),
      Finding("AGENT.md", domain.ImageUnknown("ops")),
    ])
  list.each(["[data]", "\"\"", "7"], fn(value) {
    assert problems("image: " <> value) == [FieldInvalid("image")]
    assert problems("size: " <> value) == [FieldInvalid("size")]
  })
}
