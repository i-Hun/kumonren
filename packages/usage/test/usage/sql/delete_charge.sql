-- Deletes a charge. The trigger must refuse this.
delete from usage.charge
where request_id = $1;
