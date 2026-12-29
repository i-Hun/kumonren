-- Changes the total of one share. A test uses this to make a total that no
-- reservation explains, and to put it back.
update usage.share_total
set used_micro = used_micro + $3
where account = $1 and period = $2;
