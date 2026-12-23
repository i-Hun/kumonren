-- Every team of the installation, by name.
select scope from rights.scope where scope <> 'company' order by scope;
