-- دور «محادثات فقط» (chat): يقرأ المحادثات ويرد عليها، ولا يرى قائمة العملاء ولا الحملات
begin;
set local search_path = offwhite;
alter table staff drop constraint staff_role_check;
alter table staff add constraint staff_role_check check (role in ('admin','agent','chat'));
create or replace function need_role(admin_only boolean) returns void
language plpgsql stable security definer set search_path = offwhite as $$
begin
  if not exists (select 1 from staff where user_id = auth.uid()
                 and (role = 'admin' or (role = 'agent' and not admin_only))) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
end $$;

create function need_chat() returns void
language plpgsql stable security definer set search_path = offwhite as $$
begin
  if not exists (select 1 from staff where user_id = auth.uid()) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
end $$;
revoke all on function need_chat() from public, anon, authenticated;

create or replace function inbox(p jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path = offwhite as $$
begin
  perform need_chat();
  return (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from (
    select c.id, c.name, c.phone, c.unread, c.last_message_at, c.opted_out_at,
      (select left(m.body, 80) from messages m where m.contact_id = c.id order by m.id desc limit 1) preview
    from contacts c where c.last_inbound_at is not null
    order by c.last_message_at desc limit 100) x);
end $$;

create or replace function thread(p jsonb) returns jsonb
language plpgsql security definer set search_path = offwhite as $$
declare cid bigint := (p->>'id')::bigint;
begin
  perform need_chat();
  if not exists (select 1 from contacts where id = cid and last_inbound_at is not null) then raise exception 'لا توجد محادثة'; end if;
  update contacts set unread = 0 where id = cid and unread > 0;
  return (select jsonb_build_object('id', c.id, 'name', c.name, 'phone', c.phone, 'opted_out_at', c.opted_out_at,
    'can_reply', coalesce(c.last_inbound_at > now() - interval '24 hours', false),
    'messages', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from (
      select id, direction, body, status, error, created_at from messages where contact_id = cid order by id desc limit 100) x))
    from contacts c where c.id = cid);
end $$;
commit;
