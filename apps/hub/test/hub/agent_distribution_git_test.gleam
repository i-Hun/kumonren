//// A real `git archive`, served over loopback only by the test transport.

import agent_distribution as ledger
import ffi
import gleam/bytes_tree
import gleam/erlang/atom
import gleam/erlang/process
import gleam/http.{Get}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_distribution
import hub/api_session_support
import hub/skill_source
import hub/support
import instructions
import mist
import shellout
import simplifile

const host = "git.example.test"

const repository = "https://" <> host <> "/demo/notes"

const now = 1_890_000_000

type Archive {
  Archive(commit: String, reviewed: String, bytes: BitArray)
}

fn path(commit: String) -> String {
  "/demo/notes/archive/" <> commit <> ".tar.gz"
}

fn git(directory: String, args: List(String)) -> String {
  let assert Ok(output) =
    shellout.command(run: "git", with: args, in: directory, opt: [])
  string.trim(output)
}

pub fn reviewed_git_archives_install_and_update_through_the_source_adapter_test() -> Nil {
  use database <- support.with_database
  let directory = "build/" <> support.fresh("distribution-git")
  let assert Ok(Nil) = simplifile.create_directory(directory)
  let _ =
    git(directory, ["init", "--quiet", "--template=", "--object-format=sha1"])
  let assert Ok(Nil) =
    simplifile.write(
      directory <> "/kumonren-agent.json",
      "{\"version\":1,\"name\":\"notes\",\"instructions\":true,\"skills\":[],\"schedules\":[],\"mcp\":[]}",
    )
  let original_text = "Track the project decisions."
  let updated_text = "Track decisions and open questions."
  let instructions_path = directory <> "/instructions.md"
  let assert Ok(Nil) =
    simplifile.write(instructions_path, original_text <> "\n")
  let _ = git(directory, ["add", "kumonren-agent.json", "instructions.md"])
  let first = commit(directory, "Notes")
  let assert Error(_) = local_digest(directory)
  let _ = git(directory, ["checkout", "--detach", "--quiet", first])
  let assert Ok(Nil) = simplifile.write(instructions_path, "Dirty checkout.")
  let assert Error(_) = local_digest(directory)
  let _ = git(directory, ["restore", "instructions.md"])
  let original = reviewed_archive(directory, first)

  let assert Ok(Nil) = simplifile.write(instructions_path, updated_text <> "\n")
  let _ = git(directory, ["add", "instructions.md"])
  let updated = reviewed_archive(directory, commit(directory, "Open questions"))
  let assert Ok(Nil) = simplifile.delete(directory)

  use sources <- with_sources([original, updated])
  let #(_, _, owner) =
    api_session_support.company(
      support.hub(database, None),
      "Git archive owner",
    )
  let preview = fn(archive: Archive, reviewed) {
    agent_distribution.run(
      database,
      sources,
      agent_distribution.Preview(owner, repository, archive.commit, reviewed),
      now,
    )
  }
  let apply = fn(archive: Archive, approval) {
    agent_distribution.run(
      database,
      sources,
      agent_distribution.Apply(
        owner,
        repository,
        archive.commit,
        Some(approval),
      ),
      now,
    )
  }

  assert preview(original, string.repeat("0", 64))
    == Error(agent_distribution.ReviewedContentMismatch)
  let assert Ok(report) = preview(original, original.reviewed)
  assert string.contains(report, original.commit)
  assert string.contains(report, "add instructions/personal")
  assert ledger.find(database, owner) == Ok(None)
  let first_approval = approval(report)
  let assert Ok(_) = apply(original, first_approval)
  let assert Ok(Some(saved)) = ledger.find(database, owner)
  assert #(saved.commit, saved.reviewed, saved.revision)
    == #(original.commit, original.reviewed, 1)

  assert preview(updated, original.reviewed)
    == Error(agent_distribution.ReviewedContentMismatch)
  let assert Ok(report) = preview(updated, updated.reviewed)
  assert string.contains(report, updated.commit)
  assert string.contains(report, "update instructions/personal")
  assert apply(updated, first_approval)
    == Error(agent_distribution.ApprovalChanged)
  assert ledger.find(database, owner) == Ok(Some(saved))
  let assert Ok(_) = apply(updated, approval(report))
  let assert Ok(Some(saved)) = ledger.find(database, owner)
  assert #(saved.commit, saved.reviewed, saved.revision)
    == #(updated.commit, updated.reviewed, 2)
  let assert Ok([
    instructions.Version(2, latest, _),
    instructions.Version(1, prior, _),
  ]) = instructions.recent(database, person: owner)
  assert #(latest, prior) == #(updated_text, original_text)
}

fn approval(report: String) -> String {
  let assert Ok(#(_, token)) = string.split_once(report, "approval: ")
  string.trim(token)
}

fn commit(directory: String, message: String) -> String {
  let _ =
    git(directory, [
      "-c",
      "user.name=Fixture",
      "-c",
      "user.email=fixture@example.test",
      "-c",
      "core.hooksPath=/dev/null",
      "commit",
      "--no-gpg-sign",
      "--quiet",
      "-m",
      message,
    ])
  git(directory, ["rev-parse", "HEAD"])
}

fn reviewed_archive(directory: String, commit: String) -> Archive {
  let assert Ok(digest) = local_digest(directory)
  let _ =
    git(directory, [
      "archive",
      "--format=tar.gz",
      "--prefix=notes-" <> commit <> string.repeat("x", 110) <> "/",
      "--output=notes.tar.gz",
      commit,
    ])
  let output = directory <> "/notes.tar.gz"
  let assert Ok(bytes) = simplifile.read_bits(output)
  let assert Ok(Nil) = simplifile.delete(output)
  Archive(commit, string.trim(digest), bytes)
}

fn with_sources(
  archives: List(Archive),
  run: fn(skill_source.Sources) -> Nil,
) -> Nil {
  let served =
    list.map(archives, fn(archive) { #(path(archive.commit), archive.bytes) })
  let ports = process.new_subject()
  let handler = fn(incoming: request.Request(mist.Connection)) {
    case
      incoming.method,
      request.get_header(incoming, "host"),
      list.key_find(served, incoming.path)
    {
      Get, Ok(found), Ok(bytes) if found == host ->
        response.new(200)
        |> response.set_body(mist.Bytes(bytes_tree.from_bit_array(bytes)))
      _, _, _ ->
        response.new(404) |> response.set_body(mist.Bytes(bytes_tree.new()))
    }
  }
  let assert Ok(listener) =
    mist.new(handler)
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, within: 1000)
  let origin = "http://127.0.0.1:" <> int.to_string(port)
  let sources =
    skill_source.Sources(
      hosts: [#(host, skill_source.GitHub)],
      listed: [],
      resolve: fn(_) { [[93, 184, 216, 34]] },
      download: fn(destination, name, limit) {
        // The source must pin the checked address and request the exact commit.
        // Substitute only the socket address in the test; production stays HTTPS.
        case destination {
          "https://93.184.216.34/" <> rest ->
            ffi.download(origin <> "/" <> rest, name, limit, 2000)
          _ -> Error(ffi.DownloadFailed)
        }
      },
    )
  run(sources)
  process.unlink(listener.pid)
  process.send_abnormal_exit(listener.pid, atom.create("shutdown"))
}

fn local_digest(directory: String) -> Result(String, #(Int, String)) {
  shellout.command(
    run: "python3",
    with: ["../../scripts/agent_distribution_digest.py", directory],
    in: ".",
    opt: [],
  )
}
