-- Changes a charge. The trigger must refuse this.
update usage.charge
set cost_micro = cost_micro + 1
where request_id = $1;
