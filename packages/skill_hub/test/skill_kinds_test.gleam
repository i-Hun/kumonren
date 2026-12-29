import skill_hub.{File}
import skill_kinds

pub fn an_agent_has_its_file_and_no_instructions_of_a_skill_test() -> Nil {
  assert skill_kinds.is_agent([File("AGENT.md", "unfinished")])
  assert !skill_kinds.is_agent([File("SKILL.md", ""), File("AGENT.md", "")])
  assert !skill_kinds.is_agent([File("notes.md", "")])
  assert !skill_kinds.is_agent([])
}
