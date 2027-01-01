with changes as (
  delete from autonomy.change where person = $1
), conversations as (
  delete from autonomy.conversation where person = $1
), differences as (
  delete from autonomy.difference where person = $1
), tools as (
  delete from autonomy.tool_rule where person = $1
), ceilings as (
  delete from autonomy.ceiling where board = 'person/' || $1
)
delete from autonomy.person where person = $1;
