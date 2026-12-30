-- بدء محادثة مع عميل برقمه: أول رسالة قالب معتمد، ثم رد حر بعد أن يجيب
begin;
set local search_path = offwhite;
alter table contacts add column started_at timestamptz;
create index on contacts (started_at) where started_at is not null;

create or replace function inbox(p jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path = offwhite as $$
begin
  perform need_chat();
  return (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from (
    select c.id, c.name, c.phone, c.unread, c.last_message_at, c.opted_out_at,
      (select left(m.body, 80) from messages m where m.contact_id = c.id order by m.id desc limit 1) preview
    from contacts c where c.last_inbound_at is not null or c.started_at is not null
    order by c.last_message_at desc limit 100) x);
end $$;

create or replace function thread(p jsonb) returns jsonb
language plpgsql security definer set search_path = offwhite as $$
declare cid bigint := (p->>'id')::bigint;
begin
  perform need_chat();
  if not exists (select 1 from contacts where id = cid and (last_inbound_at is not null or started_at is not null)) then raise exception 'لا توجد محادثة'; end if;
  update contacts set unread = 0 where id = cid and unread > 0;
  return (select jsonb_build_object('id', c.id, 'name', c.name, 'phone', c.phone, 'opted_out_at', c.opted_out_at,
    'started', c.last_inbound_at is null or c.last_inbound_at < c.started_at, 'can_reply', coalesce(c.last_inbound_at > now() - interval '24 hours', false),
    'messages', (select coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]') from (
      select id, direction, body, status, error, created_at from messages where contact_id = cid order by id desc limit 100) x))
    from contacts c where c.id = cid);
end $$;

-- يحجز البدء قبل الإرسال حتى لا تصل رسالتان. العميل الجديد يُحفظ بلا موافقة على الإعلانات
create function svc_start(p jsonb) returns jsonb
language plpgsql security definer set search_path = offwhite as $$
declare c contacts; cid bigint; nm text := left(trim(coalesce(p->>'name','')), 60);
begin
  if coalesce(p->>'phone','') !~ '^9665\d{8}$' then raise exception 'bad phone'; end if;
  cid := svc_contact(p->>'phone', null, nm);
  select * into c from contacts where id = cid for update;
  if c.last_inbound_at > now() - interval '24 hours' then return jsonb_build_object('id', cid, 'state', 'open'); end if;
  if c.started_at > now() - interval '24 hours' then return jsonb_build_object('id', cid, 'state', 'wait'); end if;
  if c.opted_out_at is not null and not coalesce((p->>'service')::boolean, false) then
    return jsonb_build_object('id', cid, 'state', 'optout'); end if;
  if (select count(*) from contacts where started_at > now() - interval '24 hours') >= 200 then
    return jsonb_build_object('id', cid, 'state', 'limit'); end if;
  update contacts set started_at = now() where id = cid;
  return jsonb_build_object('id', cid, 'state', 'ok', 'name', c.name, 'prev', c.started_at);
end $$;

create function svc_start_undo(p jsonb) returns jsonb
language sql security definer set search_path = offwhite as $$
  update contacts set started_at = nullif(p->>'prev','')::timestamptz where id = (p->>'id')::bigint returning 'true'::jsonb
$$;
revoke all on function svc_start(jsonb), svc_start_undo(jsonb) from public, anon, authenticated;
grant execute on function svc_start(jsonb), svc_start_undo(jsonb) to service_role;
commit;
