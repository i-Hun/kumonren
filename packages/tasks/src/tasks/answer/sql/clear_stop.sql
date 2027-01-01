-- A person who took a card over from a stopped review sends it back: the next
-- attempt has no stop of its own.
update tasks.task set review_stop = null
where task_id = $1 and not agent_review;
