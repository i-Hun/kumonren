-- Role writers all lock this row; never wait behind restore or disable.
select scope from rights.scope where scope = 'company' for update nowait;
