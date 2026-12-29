update usage.reservation
set state = 'settled'
where request_id = $1;
