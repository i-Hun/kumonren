//// Where a package of skills comes from: a commit of a repository on a host
//// that the installation allows, taken as an archive over HTTPS. No Git runs.
//// The host is resolved once, every address must be public, or private for a
//// host that the operator listed, and the request goes to the address that was
//// checked.

import ffi
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/skill_archive

const timeout_ms = 30_000

/// Why the archive of a commit is not fetched.
pub type Problem {
  CommitRequired
  InvalidUrl
  HostNotAllowed
  PrivateAddress
  NotFoundAtSource
  SourceRefused
  SourceUnreachable
  TooLarge
}

/// The list of hosts is not written as it has to be.
pub type BadHosts {
  BadHosts
}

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
    /// Those of them that the operator listed: they may have a private address.
    listed: List(String),
    /// Every address of a name, four or eight numbers each.
    resolve: fn(String) -> List(List(Int)),
    /// An address in a URL, the name of the host and the most bytes to take.
    download: fn(String, String, Int) ->
      Result(#(Int, BitArray), ffi.DownloadFailure),
  )
}

pub const public_hosts = [#("github.com", GitHub), #("gitlab.com", GitLab)]

pub fn sources(more: List(#(String, Forge))) -> Sources {
  Sources(
    hosts: list.append(public_hosts, more),
    listed: list.map(more, fn(host) { host.0 }),
    resolve: ffi.addresses,
    download: fn(url, host, limit) {
      ffi.download(url, host, limit, timeout_ms)
    },
  )
}

pub fn configured(
  get: fn(String) -> Option(String),
) -> Result(List(#(String, Forge)), BadHosts) {
  get("KUMONREN_SKILL_GIT_HOSTS") |> option.unwrap("") |> parse_hosts
}

pub fn message(problem: Problem) -> String {
  case problem {
    CommitRequired -> "a full lowercase commit hash is required"
    InvalidUrl -> "invalid HTTPS repository URL"
    HostNotAllowed -> "repository host is not approved"
    PrivateAddress -> "the Git host has an unapproved address"
    NotFoundAtSource -> "the exact commit archive was not found"
    SourceRefused -> "the Git host refused the archive"
    SourceUnreachable -> "could not reach the Git host"
    TooLarge -> "the Git archive exceeds the size limit"
  }
}

/// `host=gitlab,other=gitea`, the hosts of a company besides the public ones.
pub fn parse_hosts(value: String) -> Result(List(#(String, Forge)), BadHosts) {
  string.split(value, ",")
  |> list.map(string.trim)
  |> list.filter(fn(entry) { entry != "" })
  |> list.try_map(fn(entry) {
    use #(host, forge) <- result.try(
      string.split_once(entry, "=") |> result.replace_error(BadHosts),
    )
    use forge <- result.try(case forge {
      "github" -> Ok(GitHub)
      "gitlab" -> Ok(GitLab)
      "gitea" -> Ok(Gitea)
      _ -> Error(BadHosts)
    })
    use <- bool.guard(when: !is_segment(host), return: Error(BadHosts))
    Ok(#(string.lowercase(host), forge))
  })
}

/// The archive of `commit` of the repository at `url`.
pub fn fetch(
  sources: Sources,
  url url: String,
  commit commit: String,
) -> Result(BitArray, Problem) {
  use <- bool.guard(when: !is_commit(commit), return: Error(CommitRequired))
  use #(host, forge, segments) <- result.try(repository(sources, url))
  use #(serving, path) <- result.try(archive_path(host, forge, segments, commit))
  let allowed = case list.contains(sources.listed, host) {
    True -> fn(address) { is_public(address) || is_private(address) }
    False -> is_public
  }
  use address <- result.try(address_where(sources.resolve(serving), allowed))
  case
    sources.download(
      "https://" <> address <> path,
      serving,
      skill_archive.limit_packed,
    )
  {
    Ok(#(200, bytes)) -> Ok(bytes)
    Ok(#(404, _)) -> Error(NotFoundAtSource)
    Ok(_) -> Error(SourceRefused)
    Error(ffi.DownloadTooLarge) -> Error(TooLarge)
    Error(ffi.DownloadFailed) -> Error(SourceUnreachable)
  }
}

/// The host that serves the archive and the path there. GitHub serves it from
/// another name, and would answer with a redirect, which is not followed.
fn archive_path(
  host: String,
  forge: Forge,
  segments: List(String),
  commit: String,
) -> Result(#(String, String), Problem) {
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
        list.last(segments) |> result.replace_error(InvalidUrl),
      )
      let file = name <> "-" <> commit <> ".tar.gz"
      Ok(#(host, repository <> "/-/archive/" <> commit <> "/" <> file))
    }
    GitHub, _ | GitLab, _ | Gitea, _ -> Error(InvalidUrl)
  }
}

/// The host, its forge and the segments of a repository of an `https` URL with
/// no user, port, query or fragment.
fn repository(
  sources: Sources,
  url: String,
) -> Result(#(String, Forge, List(String)), Problem) {
  use parsed <- result.try(uri.parse(url) |> result.replace_error(InvalidUrl))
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
        |> result.replace_error(HostNotAllowed),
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
        False -> Error(InvalidUrl)
      }
    }
    _ -> Error(InvalidUrl)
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
pub fn checked_address(addresses: List(List(Int))) -> Result(String, Problem) {
  address_where(addresses, is_public)
}

fn address_where(
  addresses: List(List(Int)),
  allowed: fn(List(Int)) -> Bool,
) -> Result(String, Problem) {
  case addresses {
    [] -> Error(SourceUnreachable)
    [first, ..] ->
      case list.all(addresses, allowed) {
        True -> Ok(written(first))
        False -> Error(PrivateAddress)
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

/// An address inside a company. Loopback and link-local ones are not here, nor
/// are those at which a cloud gives out the credentials of a machine.
pub fn is_private(address: List(Int)) -> Bool {
  case address {
    [100, 100, 100, 200] -> False
    [10, _, _, _] | [192, 168, _, _] -> True
    [172, b, _, _] -> b >= 16 && b <= 31
    [100, b, _, _] -> b >= 64 && b <= 127
    [0xfd00, 0x0ec2, _, _, _, _, _, _] | [0xfd20, 0x00ce, _, _, _, _, _, _] ->
      False
    [first, _, _, _, _, _, _, _] -> first >= 0xfc00 && first <= 0xfdff
    _ -> False
  }
}

fn written(address: List(Int)) -> String {
  case address {
    [_, _, _, _] -> list.map(address, int.to_string) |> string.join(".")
    _ -> "[" <> { list.map(address, int.to_base16) |> string.join(":") } <> "]"
  }
}
