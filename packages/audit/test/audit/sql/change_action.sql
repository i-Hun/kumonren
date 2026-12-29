update audit.action
set outcome = 'allowed'
where target = $1;
