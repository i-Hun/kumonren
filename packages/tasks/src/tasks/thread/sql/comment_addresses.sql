-- Where one person's comments on a card were sent. Only a comment that a person
-- wrote gets an address, and it stays after an edit or removal.
select session_id, sequence from tasks.thread_delivery
where task_id = $1 and author = $2;
