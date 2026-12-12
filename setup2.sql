-- ШАГ 6: добавки (жеребьёвка, тест, авто-запуск). Вставить в SQL Editor и нажать Run.
alter table participants drop constraint if exists participants_user_id_fkey;

create or replace function do_draw(gid uuid) returns text language plpgsql security definer set search_path=public as $$
declare ids uuid[]; n int; p uuid[]; ok boolean; t int:=0; i int;
begin
 if auth.uid() is not null and not is_admin() then return 'нет прав'; end if;
 if exists(select 1 from pairs where game_id=gid) then return 'жеребьёвка уже проведена'; end if;
 select array_agg(id) into ids from participants where game_id=gid;
 n:=coalesce(array_length(ids,1),0);
 if n<3 then return 'нужно минимум 3 участника'; end if;
 while t<3000 loop
  t:=t+1;
  select array_agg(x order by random()) into p from unnest(ids) x;
  ok:=true;
  for i in 1..n loop
   if exists(select 1 from exclusions where game_id=gid and ((a=p[i] and b=p[i%n+1]) or (b=p[i] and a=p[i%n+1]))) then ok:=false; exit; end if;
  end loop;
  if ok then
   for i in 1..n loop insert into pairs values(gid,p[i],p[i%n+1]); end loop;
   update games set status='drawn' where id=gid;
   return 'ok';
  end if;
 end loop;
 return 'с такими исключениями пары не сходятся';
end $$;

create or replace function reset_draw(gid uuid) returns void language sql security definer set search_path=public as $$
 delete from messages where game_id=gid and is_admin();
 delete from pairs where game_id=gid and is_admin();
 update games set status='open' where id=gid and is_admin() $$;

create or replace function seed_test(gid uuid,k int) returns void language sql security definer set search_path=public as $$
 insert into participants(game_id,user_id,name,city,address,wishes)
 select gid,gen_random_uuid(),'Тест '||g,'Москва','ул. Тестовая '||g,array['Пластинка','Наушники','Носки'] from generate_series(1,k) g where is_admin() $$;

create or replace function my_giver(gid uuid) returns uuid language sql security definer stable set search_path=public as $$
 select giver_id from pairs where game_id=gid and receiver_id in (select id from participants where user_id=auth.uid()) limit 1 $$;

revoke execute on function do_draw(uuid), reset_draw(uuid), seed_test(uuid,int), my_giver(uuid) from public, anon;
grant execute on function do_draw(uuid), reset_draw(uuid), seed_test(uuid,int), my_giver(uuid) to authenticated;
revoke execute on function redeem_admin_key(text), game_count(uuid) from public;
grant execute on function game_count(uuid) to anon, authenticated;
grant execute on function redeem_admin_key(text) to authenticated;

create extension if not exists pg_cron;
select cron.schedule('auto-draw','* * * * *',$$ select do_draw(id) from games where status='open' and draw_at is not null and draw_at<=now() $$);

create policy a_self on admins for select using (user_id=auth.uid());
