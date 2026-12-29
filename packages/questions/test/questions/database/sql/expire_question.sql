-- A test moves a question far enough into the past to be expired for any
-- allowed wait.
update questions.question
set
  created_at = created_at - interval '2 days',
  expires_at = expires_at - interval '2 days'
where question_id = $1;
