select count(*)::int as found from memory.record where text = $1;
