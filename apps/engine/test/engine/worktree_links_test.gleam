//// Committed symbolic links: a switch accepts only those that stay inside.

import engine/task_checkout_git_test as git
import engine/worktree_git_test as worktree
import gleam/list
import gleam/string

fn commit(dir: String, base: String, links: String) -> String {
  let assert Ok(head) =
    git.shell(dir, "cd project; git reset -q --hard \"$1\"; git clean -qfd
mkdir sub; printf nested > sub/inner
" <> links <> "
git add -A; git commit -qm links; git rev-parse HEAD", [base])
  string.trim(head)
}

pub fn committed_links_inside_the_checkout_are_read_through_test() -> Nil {
  use dir, base <- git.fixture
  let head =
    commit(
      dir,
      base,
      "ln -s same to-file; ln -s sub to-dir; ln -s ../same sub/up
ln -s .. sub/root; ln -s to-file chain; ln -s sub/inner $'spaced \\n name'",
    )
  let launcher = worktree.local(dir)
  let answer = worktree.switch(launcher, "/worktree " <> head, "kept")
  assert string.contains(answer, head)
  let read = fn(file, expected) {
    worktree.check_file(launcher, "conversation-a", "kept", file, expected)
  }
  read("to-file", "original")
  read("to-dir/inner", "nested")
  read("sub/up", "original")
  read("sub/root/chain", "original")
  assert worktree.switch(launcher, "/worktree " <> head, "kept") == answer
}

pub fn committed_links_leaving_the_checkout_are_refused_test() -> Nil {
  use links <- list.each([
    "ln -s ../../../../location out",
    "ln -s /etc/hostname out",
    // Lexically inside; the first link makes `..` leave the checkout.
    "ln -s .. sub/top; ln -s sub/top/../location out",
    "ln -s ../nothing-here out",
    "ln -s .git/config out",
    "ln -s .. sub/top; ln -s sub/top/.git out",
    "ln -s two one; ln -s one two",
    // Inside only while the checkout is still being prepared.
    "ln -s ../tree/same out",
  ])
  use dir, base <- git.fixture
  let assert Ok(_) = git.shell(dir, "printf sandbox-home > location", [])
  let launcher = worktree.local(dir)
  let head = commit(dir, base, links)
  let answer = worktree.switch(launcher, "/worktree " <> head, "kept")
  assert string.contains(answer, "unsafe")
  worktree.check_file(
    launcher,
    "conversation-a",
    "kept",
    "location",
    "sandbox-home",
  )
}
