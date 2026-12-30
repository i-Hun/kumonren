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
import gleam/option.{None, Some}
import gleam/string
import hub/agent_distribution
import hub/api_session_support
import hub/skill_source
import hub/support
import mist
import shellout
import simplifile

const host = "git.example.test"

fn git(directory: String, args: List(String)) -> String {
  let assert Ok(output) =
    shellout.command(run: "git", with: args, in: directory, opt: [])
  string.trim(output)
}

pub fn preview_reads_a_pinned_git_archive_through_the_source_adapter_test() -> Nil {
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
  let assert Ok(Nil) =
    simplifile.write(
      directory <> "/instructions.md",
      "Track the project decisions.\n",
    )
  let _ = git(directory, ["add", "kumonren-agent.json", "instructions.md"])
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
      "Notes",
    ])
  let commit = git(directory, ["rev-parse", "HEAD"])
  let assert Error(_) = local_digest(directory)
  let _ = git(directory, ["checkout", "--detach", "--quiet", commit])
  let assert Ok(digest) = local_digest(directory)
  let assert Ok(Nil) =
    simplifile.write(directory <> "/instructions.md", "Dirty checkout.")
  let assert Error(_) = local_digest(directory)
  let _ = git(directory, ["restore", "instructions.md"])
  let _ =
    git(directory, [
      "archive",
      "--format=tar.gz",
      "--prefix=notes-" <> commit <> string.repeat("x", 110) <> "/",
      "--output=notes.tar.gz",
      commit,
    ])
  let assert Ok(bytes) = simplifile.read_bits(directory <> "/notes.tar.gz")
  let assert Ok(Nil) = simplifile.delete(directory)

  let path = "/demo/notes/archive/" <> commit <> ".tar.gz"
  let ports = process.new_subject()
  let handler = fn(incoming: request.Request(mist.Connection)) {
    case
      incoming.method == Get
      && incoming.path == path
      && request.get_header(incoming, "host") == Ok(host)
    {
      True ->
        response.new(200)
        |> response.set_body(mist.Bytes(bytes_tree.from_bit_array(bytes)))
      False ->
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
        case destination == "https://93.184.216.34" <> path {
          True -> ffi.download(origin <> path, name, limit, 2000)
          False -> Error(ffi.DownloadFailed)
        }
      },
    )
  let #(_, _, owner) =
    api_session_support.company(
      support.hub(database, None),
      "Git archive owner",
    )
  let repository = "https://" <> host <> "/demo/notes"
  let preview = fn(reviewed) {
    agent_distribution.run(
      database,
      sources,
      agent_distribution.Preview(owner, repository, commit, reviewed),
      1_890_000_000,
    )
  }
  let wrong = preview(string.repeat("0", 64))
  let match = preview(string.trim(digest))
  let assert Ok(report) = match
  let assert Ok(#(_, approval)) = string.split_once(report, "approval: ")
  let before = ledger.find(database, owner)
  let applied =
    agent_distribution.run(
      database,
      sources,
      agent_distribution.Apply(
        owner,
        repository,
        commit,
        Some(string.trim(approval)),
      ),
      1_890_000_000,
    )
  process.unlink(listener.pid)
  process.send_abnormal_exit(listener.pid, atom.create("shutdown"))
  assert wrong == Error(agent_distribution.ReviewedContentMismatch)
  assert before == Ok(None)
  let assert Ok(_) = applied
  let assert Ok(Some(saved)) = ledger.find(database, owner)
  assert saved.reviewed == string.trim(digest)
  assert string.contains(report, commit)
  assert string.contains(report, "add instructions/personal")
}

fn local_digest(directory: String) -> Result(String, #(Int, String)) {
  shellout.command(
    run: "python3",
    with: ["../../scripts/agent_distribution_digest.py", directory],
    in: ".",
    opt: [],
  )
}
