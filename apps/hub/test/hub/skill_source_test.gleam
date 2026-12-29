//// What may be fetched, and from which address.

import ffi
import gleam/list
import gleam/string
import hub/skill_source.{type Sources, Sources}

const commit = "7fd1a60b01f91b314f59955a4e4d4e80d8edf11d"

const public = [93, 184, 216, 34]

/// Every name has these addresses, and a download says what it was asked.
fn sources(addresses: List(List(Int))) -> Sources {
  Sources(
    hosts: [
      #("git.example.test", skill_source.GitLab),
      ..skill_source.public_hosts
    ],
    listed: [],
    resolve: fn(_) { addresses },
    download: fn(url, host, _) { Ok(#(200, <<url:utf8, " ":utf8, host:utf8>>)) },
  )
}

fn fetch(
  url: String,
  addresses: List(List(Int)),
) -> Result(BitArray, skill_source.Problem) {
  skill_source.fetch(sources(addresses), url:, commit:)
}

pub fn the_request_goes_to_the_checked_address_test() -> Nil {
  assert fetch("https://github.com/octo/kit.git", [public])
    == Ok(<<
      "https://93.184.216.34/octo/kit/tar.gz/":utf8, commit:utf8,
      " codeload.github.com":utf8,
    >>)
  assert fetch("https://git.example.test/group/sub/kit", [public])
    == Ok(<<
      "https://93.184.216.34/group/sub/kit/-/archive/":utf8, commit:utf8,
      "/kit-":utf8, commit:utf8, ".tar.gz git.example.test":utf8,
    >>)
}

pub fn a_private_address_is_refused_even_beside_a_public_one_test() -> Nil {
  use address <- list.each([
    [0, 0, 0, 0],
    [10, 1, 2, 3],
    [100, 64, 0, 1],
    [127, 0, 0, 1],
    [169, 254, 169, 254],
    [172, 31, 0, 1],
    [192, 168, 1, 1],
    [198, 18, 0, 1],
    [224, 0, 0, 1],
    [0, 0, 0, 0, 0, 0, 0, 1],
    [0, 0, 0, 0, 0, 0xffff, 0x7f00, 1],
    [0x64, 0xff9b, 0, 0, 0, 0, 0x0a00, 1],
    [0xfc00, 0, 0, 0, 0, 0, 0, 1],
    [0xfe80, 0, 0, 0, 0, 0, 0, 1],
    [0x2002, 0x0a00, 0x0001, 0, 0, 0, 0, 1],
    [0x2001, 0xdb8, 0, 0, 0, 0, 0, 1],
  ])
  assert !skill_source.is_public(address)
  assert fetch("https://git.example.test/a/b", [public, address])
    == Error(skill_source.PrivateAddress)
}

/// The hub builds this from the setting of the operator, not from the test.
fn with_listed_host(addresses: List(List(Int))) -> Sources {
  let assert Ok(more) = skill_source.parse_hosts("git.example.test=gitlab")
  Sources(
    ..skill_source.sources(more),
    resolve: fn(_) { addresses },
    download: fn(url, host, _) { Ok(#(200, <<url:utf8, " ":utf8, host:utf8>>)) },
  )
}

pub fn a_host_that_the_operator_listed_may_be_private_test() -> Nil {
  let get = fn(url, addresses) {
    skill_source.fetch(with_listed_host(addresses), url:, commit:)
  }
  use #(address, shown) <- list.each([
    #([10, 1, 2, 3], "10.1.2.3"),
    #([172, 16, 0, 1], "172.16.0.1"),
    #([192, 168, 1, 1], "192.168.1.1"),
    #([100, 64, 0, 1], "100.64.0.1"),
    #([0xfd12, 0, 0, 0, 0, 0, 0, 1], "[FD12:0:0:0:0:0:0:1]"),
  ])
  // The request still goes to the checked address, under the name of the host.
  assert get("https://git.example.test/group/kit", [address, public])
    == Ok(<<
      "https://":utf8, shown:utf8, "/group/kit/-/archive/":utf8, commit:utf8,
      "/kit-":utf8, commit:utf8, ".tar.gz git.example.test":utf8,
    >>)
  // Any other host has to be public.
  assert get("https://github.com/octo/kit", [address, public])
    == Error(skill_source.PrivateAddress)
}

pub fn a_listed_host_is_never_this_machine_nor_its_cloud_test() -> Nil {
  use address <- list.each([
    [0, 0, 0, 0],
    [127, 0, 0, 1],
    [169, 254, 169, 254],
    [100, 100, 100, 200],
    [224, 0, 0, 1],
    [0, 0, 0, 0, 0, 0, 0, 1],
    [0, 0, 0, 0, 0, 0xffff, 0x7f00, 1],
    [0, 0, 0, 0, 0, 0xffff, 0x0a00, 1],
    [0xfe80, 0, 0, 0, 0, 0, 0, 1],
    [0xfd00, 0x0ec2, 0, 0, 0, 0, 0, 0x0254],
    [0xfd20, 0x00ce, 0, 0, 0, 0, 0, 0x0254],
  ])
  assert skill_source.fetch(
      with_listed_host([[10, 1, 2, 3], address]),
      url: "https://git.example.test/group/kit",
      commit:,
    )
    == Error(skill_source.PrivateAddress)
}

pub fn public_addresses_pass_test() -> Nil {
  assert skill_source.is_public(public)
  assert skill_source.is_public([172, 32, 0, 1])
  assert skill_source.is_public([0x2606, 0x50c0, 0x8000, 0, 0, 0, 0, 0x154])
}

pub fn only_a_plain_https_address_of_an_allowed_host_is_taken_test() -> Nil {
  let refused = fn(url) { fetch(url, [public]) }
  assert refused("https://other.example.com/a/b")
    == Error(skill_source.HostNotAllowed)
  assert refused("https://127.0.0.1/a/b") == Error(skill_source.HostNotAllowed)
  use url <- list.each([
    "http://github.com/a/b",
    "git@github.com:a/b",
    "https://user@github.com/a/b",
    "https://github.com:8443/a/b",
    "https://github.com/a/b?ref=main",
    "https://github.com/a/../b",
    "https://github.com/a%2fb/c",
    "https://github.com/a",
  ])
  assert refused(url) == Error(skill_source.InvalidUrl)
}

pub fn a_branch_is_no_commit_test() -> Nil {
  use commit <- list.each(["main", "7fd1a60", string.repeat("A", 40)])
  assert skill_source.fetch(
      sources([public]),
      url: "https://github.com/a/b",
      commit:,
    )
    == Error(skill_source.CommitRequired)
}

pub fn a_failed_download_has_one_word_test() -> Nil {
  let answer = fn(answer) {
    skill_source.fetch(
      Sources(..sources([public]), download: fn(_, _, _) { answer }),
      url: "https://github.com/a/b",
      commit:,
    )
  }
  assert answer(Ok(#(404, <<>>))) == Error(skill_source.NotFoundAtSource)
  assert answer(Ok(#(302, <<>>))) == Error(skill_source.SourceRefused)
  assert answer(Error(ffi.DownloadTooLarge)) == Error(skill_source.TooLarge)
  assert answer(Error(ffi.DownloadFailed))
    == Error(skill_source.SourceUnreachable)
  assert fetch("https://github.com/a/b", [])
    == Error(skill_source.SourceUnreachable)
}

pub fn hosts_of_a_company_name_their_forge_test() -> Nil {
  assert skill_source.parse_hosts("git.example.test=gitlab, code.test=gitea,")
    == Ok([
      #("git.example.test", skill_source.GitLab),
      #("code.test", skill_source.Gitea),
    ])
  assert skill_source.parse_hosts("") == Ok([])
  assert skill_source.parse_hosts("git.example.test")
    == Error(skill_source.BadHosts)
  assert skill_source.parse_hosts("a/b=gitlab") == Error(skill_source.BadHosts)
  assert skill_source.parse_hosts("git.example.test=svn")
    == Error(skill_source.BadHosts)
}
