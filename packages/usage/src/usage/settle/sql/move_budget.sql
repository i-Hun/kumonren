-- Returns the hold and adds the real cost. The cost may be above the maximum;
-- it is recorded as it is, the debit is never cut.
-- Only the local meter can defer the disk wait.
update usage.budget
set reserved_micro = reserved_micro - $3,
    settled_micro = settled_micro + $4
where account = $1 and period = $2
returning set_config(
  'synchronous_commit',
  case when current_setting('synchronous_standby_names') <> '' then
         case when current_setting('synchronous_commit') = 'remote_apply' then 'remote_apply'
              else 'on' end
       when $5 then 'off' else current_setting('synchronous_commit') end,
  true
) as commit_mode;
