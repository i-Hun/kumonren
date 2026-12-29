-- Who created this scope.
select created_by from rights.scope where scope = $1;
