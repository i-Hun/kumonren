-- The stream has no tenure. Fence its transaction against the current one.
select jobs.fence(set_config('application_name', 'kumonren:' || epoch, true)) as backend
from jobs.leadership;
