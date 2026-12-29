-- Deleting registrations also clears the owner's conversation selections.
delete from sessions.machine where person_id = $1;
