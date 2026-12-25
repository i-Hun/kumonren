-- Ends the lease. The position never goes back.
update audit.forwarding
set sent = greatest(sent, $1), next_at = now()
where only_row;
