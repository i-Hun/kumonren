//// Launcher operations and the sandboxes of sessions and turns.

import sessions/domain
import sessions/sandbox_operation/command
import sessions/sandbox_operation/postgres
import sessions/sandbox_operation/stuck

pub const admit = postgres.admit

pub const withdraw = postgres.withdraw

/// On success the hub must finish its own id after the callback stops.
pub const hold_command = postgres.hold_command

/// With the live claim locked in the caller's transaction.
pub const lock_command = command.lock

/// With the original launcher command locked in the same transaction.
pub const hold_locked = command.hold

pub const finish = postgres.finish

/// For a restored database: finishes every open operation.
pub const finish_all = postgres.finish_all

/// A sandbox that waits for the end of work whose launcher is gone.
pub const take_stuck = stuck.take

pub const ended = postgres.ended

/// The sandboxes whose files outlive a turn, for a backup.
pub const personal = postgres.personal

pub const release = postgres.release

/// The name of the sandbox of one turn, by its id.
pub const turn_name = domain.turn_sandbox_name

/// The name of the disk of a task, by a digest of the task.
pub const task_disk_name = domain.task_disk_name

pub const unconfirmed = postgres.unconfirmed
