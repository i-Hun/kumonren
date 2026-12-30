//// Terminal diagnostics without raw archive, database, URL or credential data.

import hub/agent_distribution.{
  type Refusal, ApprovalChanged, BadGitHosts, CommitChanged,
  DifferentDistribution, Fetch, Manifest, MissingApproval, NotStored,
  PersonNotActive, PersonUnreadable, Removal, Resource, ReviewedContentMismatch,
}
import hub/agent_distribution/manifest
import hub/agent_distribution/resources
import hub/skill_source

pub fn message(refusal: Refusal) -> String {
  case refusal {
    BadGitHosts -> "invalid KUMONREN_SKILL_GIT_HOSTS setting"
    PersonNotActive -> "agent distribution requires an existing active person"
    PersonUnreadable(_) -> "could not check the person"
    MissingApproval ->
      "approval required; use agent-distribution preview with the independently reviewed digest, then pass --approve TOKEN"
    ReviewedContentMismatch ->
      "the Git archive does not match an independently reviewed SHA-256 inventory; check the reviewed checkout"
    ApprovalChanged ->
      "approval does not match this person, commit, reviewed content or prior revision; preview again"
    Fetch(problem) -> "Git distribution: " <> skill_source.message(problem)
    Manifest(manifest.UnreadableArchive(_)) ->
      "the Git archive is unsupported, too large, unreadable or contains unsafe entries"
    Manifest(manifest.Paths) ->
      "the archive must contain only the manifest and its declared files, without duplicates"
    Manifest(manifest.Schema) ->
      "kumonren-agent.json does not match the v1 manifest schema"
    Manifest(manifest.Instructions) ->
      "instructions.md must be short, nonempty plain text"
    Manifest(manifest.Skill(name)) -> "invalid plain skill package: " <> name
    DifferentDistribution ->
      "this person already has a distribution with a different name or source"
    CommitChanged ->
      "the Git archive differs from the previously applied content of this commit"
    Removal(kind, name) ->
      "removal is not supported for managed "
      <> kind
      <> "/"
      <> name
      <> "; nothing was changed"
    Resource(kind, name, refusal) ->
      kind <> "/" <> name <> ": " <> resources.message(refusal)
    NotStored(_) -> "the distribution database operation could not be completed"
  }
}
