with destination as (
  insert into sessions.session (session_id, last_sequence, sandbox_name, model_name)
  values ($1, cardinality($5::text[]), $2, $3)
  returning session_id
), prefix as (
  insert into sessions.message
    (session_id, sequence, request_key, body, delivery, automated, copied_answer, copied_attachment)
  select destination.session_id, words.sequence, 'copied/' || words.sequence,
         words.body, 'copied', false, nullif(words.answer, ''), words.attachment
  from destination
  cross join unnest($5::text[], $6::text[], $7::boolean[]) with ordinality as words(body, answer, attachment, sequence)
)
insert into sessions.branch_request
  (source_id, request_key, sequence, assistant, destination_id, name)
select $8, $9, $10, $11, destination.session_id, $4 from destination;
