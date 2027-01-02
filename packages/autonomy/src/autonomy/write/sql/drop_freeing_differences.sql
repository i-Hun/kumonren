-- What the person wants to be asked about stays when they change the mode.
delete from autonomy.difference where person = $1 and value = 'agent';
