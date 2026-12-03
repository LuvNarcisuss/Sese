-- Keep the original product ID valid for pending orders and historical ledgers.
create or replace function private.diamond_pack(product text) returns integer
language sql immutable strict set search_path = '' as $$
  select case product
    when 'uohawcxkafqpasyj' then 400 when 'mzrzpodxjhimaake' then 800
    when 'mdlygzxdpozvvlbw' then 2450
    when 'neiku_98' then 5150 when 'dcfaerebmpzalupy' then 5150
    when 'xxxtadehqhqxgkwn' then 10800 when 'vfjqemzkpltxrhdc' then 16900
    when 'qotneepcamgqzzcw' then 29400 when 'gwnrbskxvtdqhyfm' then 42900
    when 'cwunwzuwnpqpyrgu' then 63700 end;
$$;
