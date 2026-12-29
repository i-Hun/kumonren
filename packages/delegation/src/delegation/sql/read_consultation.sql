select digest, answered_at is not null as answered,
       deadline <= clock_timestamp() as expired
from delegation.consultation
where turn_id = $1 and request_id = $2;
