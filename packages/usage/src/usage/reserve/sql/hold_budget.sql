 -- Adds the maximum of a new reservation to what the budget holds, if it fits
 -- with the required headroom. After a wait the condition sees the new values.
-- Only a local commit can defer the disk wait until mark_sent.
update usage.budget
set reserved_micro = reserved_micro + $3
where account = $1 and period = $2
   and reserved_micro + settled_micro + $3 + $4 <= limit_micro
returning account, set_config(
  'synchronous_commit',
  case when current_setting('synchronous_standby_names') = '' then 'off'
       when current_setting('synchronous_commit') = 'remote_apply' then 'remote_apply'
       else 'on' end,
  true
) as commit_mode;
