//// The part of the bridge that is about the memory of processes.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom.{type Atom}
import gleam/erlang/process.{type Pid}
import gleam/erlang/reference.{type Reference}
import gleam/result

/// The same value, but no process that gets it holds a copy. It stays until the
/// VM ends, so this is for a value that is made once at the start.
pub fn share(value: a) -> a {
  let key = reference.new()
  put(key, value)
  get(key)
}

@external(erlang, "persistent_term", "put")
fn put(key: Reference, value: a) -> Atom

@external(erlang, "persistent_term", "get")
fn get(key: Reference) -> a

/// Gives back what the calling process does not need any more. Erlang does it
/// only when a process grows, so one that begins to wait keeps its garbage.
pub fn collect_garbage() -> Nil {
  garbage_collect()
  Nil
}

@external(erlang, "erlang", "garbage_collect")
fn garbage_collect() -> Bool

/// The process has ended and no longer holds memory.
pub type Failure {
  ProcessEnded
}

/// The bytes that a process holds, without its large binaries.
pub fn memory_of(pid: Pid) -> Result(Int, Failure) {
  process_info(pid, atom.create("memory"))
  |> decode.run(decode.at([1], decode.int))
  |> result.replace_error(ProcessEnded)
}

@external(erlang, "erlang", "process_info")
fn process_info(pid: Pid, item: Atom) -> Dynamic
