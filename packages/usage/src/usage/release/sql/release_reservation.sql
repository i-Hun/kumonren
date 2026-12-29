update usage.reservation
set state = 'released'
where request_id = $1;
