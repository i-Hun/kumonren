select scope from wiki.switch where scope in ('installation', $1) and enabled
order by scope for share;
