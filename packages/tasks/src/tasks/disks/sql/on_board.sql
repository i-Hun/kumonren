-- Whether this is the disk of a card of this board.
select name from tasks.card_disk where board_id = $1 and name = $2;
