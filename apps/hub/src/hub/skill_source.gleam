//// Where a package of skills comes from: a commit of a repository on a host
//// that the installation allows, taken as an archive over HTTPS. No Git runs.
//// The host is resolved once, every address must be public, and the request
//// goes to the address that was checked (ADR-0068).

import ffi
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/skill_archive

const timeout_ms = 30_000

/// How a host names the archive of a commit.
pub type Forge {
  GitHub
  GitLab
  Gitea
}

/// The hosts that may be asked, and how the hub reaches them. Tests give their
/// own `resolve` and `download`.
pub type Sources {
  Sources(
    hosts: List(#(String, Forge)),
    /// Every address of a name, four or eight numbers each.
    resolve: fn(String) -> List(List(Int)),
    /// An address in a URL, the name of the host and the most bytes to take.
    download: fn(String, String, Int) -> Result(#(Int, BitArray), String),
  )
}

pub const public_hosts = [#("github.com", GitHub), #("gitlab.com", GitLab)]

pub fn sources(more: List(#(String, Forge))) -> Sources {
  Sources(
    hosts: list.append(public_hosts, more),
    resolve: ffi.addresses,
    download: fn(url, host, limit) {
      ffi.download(url, host, limit, timeout_ms)
    },
  )
}

/// `host=gitlab,other=gitea`, the hosts of a company besides the public ones.
pub fn parse_hosts(value: String) -> Result(List(#(String, Forge)), Nil) {
  string.split(value, ",")
  |> list.map(string.trim)
  |> list.filter(fn(entry) { entry != "" })
  |> list.try_map(fn(entry) {
    use #(host, forge) <- result.try(string.split_once(entry, "="))
    use forge <- result.try(case forge {
      "github" -> Ok(GitHub)
      "gitlab" -> Ok(GitLab)
      "gitea" -> Ok(Gitea)
      _ -> Error(Nil)
    })
    use <- bool.guard(when: !is_segment(host), return: Error(Nil))
    Ok(#(string.lowercase(host), forge))
  })
}

/// The archive of `commit` of the repository at `url`. `Error` is a word of
/// `docs/openapi.json`.
pub fn fetch(
  sources: Sources,
  url url: String,
  commit commit: String,
) -> Result(BitArray, String) {
  use <- bool.guard(when: !is_commit(commit), return: Error("commit_required"))
  use #(host, forge, segments) <- result.try(repository(sources, url))
  use #(serving, path) <- result.try(archive_path(host, forge, segments, commit))
  use address <- result.try(checked_address(sources, serving))
  case
    sources.download(
      "https://" <> address <> path,
      serving,
      skill_archive.limit_packed,
    )
  {
    Ok(#(200, bytes)) -> Ok(bytes)
    Ok(#(404, _)) -> Error("not_found_at_source")
    Ok(_) -> Error("source_refused")
    Error("too_large") -> Error("too_large")
    Error(_) -> Error("source_unreachable")
  }
}

/// The host that serves the archive and the path there. GitHub serves it from
/// another name, and would answer with a redirect, which is not followed.
fn archive_path(
  host: String,
  forge: Forge,
  segments: List(String),
  commit: String,
) -> Result(#(String, String), String) {
  let repository = "/" <> string.join(segments, "/")
  case forge, segments {
    GitHub, [_, _] -> {
      let serving = case host {
        "github.com" -> "codeload.github.com"
        _ -> host
      }
      let path = case host {
        "github.com" -> repository <> "/tar.gz/" <> commit
        _ -> repository <> "/archive/" <> commit <> ".tar.gz"
      }
      Ok(#(serving, path))
    }
    Gitea, [_, _] ->
      Ok(#(host, repository <> "/archive/" <> commit <> ".tar.gz"))
    GitLab, [_, _, ..] -> {
      use name <- result.try(
        list.last(segments) |> result.replace_error("invalid_url"),
      )
      let file = name <> "-" <> commit <> ".tar.gz"
      Ok(#(host, repository <> "/-/archive/" <> commit <> "/" <> file))
    }
    GitHub, _ | GitLab, _ | Gitea, _ -> Error("invalid_url")
  }
}

/// The host, its forge and the segments of a repository of an `https` URL with
/// no user, port, query or fragment.
fn repository(
  sources: Sources,
  url: String,
) -> Result(#(String, Forge, List(String)), String) {
  use parsed <- result.try(
    uri.parse(url) |> result.replace_error("invalid_url"),
  )
  case parsed {
    uri.Uri(
      scheme: Some("https"),
      userinfo: None,
      host: Some(host),
      port:,
      query: None,
      fragment: None,
      path:,
    )
      if port == None || port == Some(443)
    -> {
      let host = string.lowercase(host)
      use forge <- result.try(
        list.key_find(sources.hosts, host)
        |> result.replace_error("host_not_allowed"),
      )
      let segments =
        string.split(path, "/") |> list.filter(fn(part) { part != "" })
      let segments = case list.reverse(segments) {
        [last, ..before] ->
          case string.ends_with(last, ".git") {
            True -> list.reverse([string.drop_end(last, 4), ..before])
            False -> segments
          }
        [] -> []
      }
      case segments != [] && list.all(segments, is_segment) {
        True -> Ok(#(host, forge, segments))
        False -> Error("invalid_url")
      }
    }
    _ -> Error("invalid_url")
  }
}

fn is_segment(part: String) -> Bool {
  part != ""
  && part != "."
  && part != ".."
  && list.all(string.to_graphemes(part), string.contains(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_",
    _,
  ))
}

/// A full object name: a branch or a tag could move.
fn is_commit(commit: String) -> Bool {
  let length = string.length(commit)
  { length == 40 || length == 64 }
  && list.all(string.to_graphemes(commit), string.contains(
    "0123456789abcdef",
    _,
  ))
}

/// One address of the host, as it goes into a URL, only if all of them are
/// public: a name may answer with a private one the next time.
fn checked_address(sources: Sources, host: String) -> Result(String, String) {
  case sources.resolve(host) {
    [] -> Error("source_unreachable")
    [first, ..] as addresses ->
      case list.all(addresses, is_public) {
        True -> Ok(written(first))
        False -> Error("private_address")
      }
  }
}

/// Public unicast. For IPv6 only the global block, without the ranges that
/// carry an IPv4 address inside or are for documentation.
pub fn is_public(address: List(Int)) -> Bool {
  case address {
    [a, b, c, _] ->
      !{
        a == 0
        || a == 10
        || a == 127
        || a >= 224
        || a == 100
        && b >= 64
        && b <= 127
        || a == 169
        && b == 254
        || a == 172
        && b >= 16
        && b <= 31
        || a == 192
        && b == 168
        || a == 192
        && b == 0
        && { c == 0 || c == 2 }
        || a == 192
        && b == 88
        && c == 99
        || a == 198
        && { b == 18 || b == 19 }
        || a == 198
        && b == 51
        && c == 100
        || a == 203
        && b == 0
        && c == 113
      }
    [first, second, _, _, _, _, _, _] ->
      first >= 0x2000
      && first <= 0x3fff
      && first != 0x2002
      && !{ first == 0x2001 && { second < 0x200 || second == 0xdb8 } }
    _ -> False
  }
}

fn written(address: List(Int)) -> String {
  case address {
    [_, _, _, _] -> list.map(address, int.to_string) |> string.join(".")
    _ -> "[" <> { list.map(address, int.to_base16) |> string.join(":") } <> "]"
  }
}
