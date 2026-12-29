-- Later turns of these sessions get sandboxes of their own.
update sessions.session set sandbox_name = ':turn' where sandbox_name = $1;
