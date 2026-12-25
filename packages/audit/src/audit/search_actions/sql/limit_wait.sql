-- For this transaction only.
select set_config('lock_timeout', '2s', true) as lock_timeout;
