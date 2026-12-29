-- Without a row the account has no limit.
delete from usage.cap where account = $1 and period = $2;
