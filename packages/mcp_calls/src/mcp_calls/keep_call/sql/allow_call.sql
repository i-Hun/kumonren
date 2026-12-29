-- The hub resolves the list independently before allowing this exact action.
update mcp_calls.call
set allowed_at = clock_timestamp()
where turn_id = $1 and call_id = $2 and digest = $3
  and allowed_at is null and result is null
returning call_id;
