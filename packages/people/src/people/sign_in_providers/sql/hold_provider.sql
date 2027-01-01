-- Nobody turns the provider off until the transaction ends.
select name from people.sign_in_provider
where issuer = $1 and enabled
for share;
