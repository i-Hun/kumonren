-- Text keys identify their turn even on old reservations. Image keys stay
-- the same across billing changes, so ownership comes from the reservation.
select coalesce(max(maximum_micro), 0)::bigint as maximum_micro
from usage.reservation
where turn_id = $1
  and not delegated
  and (starts_with(request_id, $1 || '/') or starts_with(request_id, 'image-'));
