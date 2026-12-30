-- الصور والصوتيات والملفات في المحادثات. الملفات في مخزن خاص لا يُفتح إلا عبر الدالة ow-admin
begin;
set local search_path = offwhite;
alter table messages add column media jsonb;   -- type, mime, name, caption, id (لدى Meta), path (في المخزن)

create or replace function svc_inbound(p jsonb) returns jsonb
language plpgsql security definer set search_path = offwhite as $$
declare cid bigint; k text; act text := null; ts timestamptz := least(now(), coalesce(to_timestamp((p->>'ts')::bigint), now()));
begin
  cid := svc_contact(nullif(p->>'phone',''), nullif(p->>'bsuid',''), p->>'name');
  insert into messages (contact_id, direction, body, wamid, created_at, media)
    values (cid, 'in', left(p->>'body', 4000), p->>'wamid', ts, nullif(p->'media', 'null'::jsonb)) on conflict (wamid) do nothing;
  if not found then return '{"duplicate":true}'; end if;
  update contacts set last_inbound_at = greatest(last_inbound_at, ts), last_message_at = now(), unread = unread + 1 where id = cid;
  k := lower(trim(regexp_replace(translate(coalesce(p->>'body',''), 'أإآ.!؟', 'ااا'), '\s+', ' ', 'g')));
  if k in ('ايقاف','ايقاف الرسائل','ايقاف العروض','وقف','الغاء','الغاء الاشتراك','stop','unsubscribe') then
    act := 'optout';
    update contacts set opted_out_at = coalesce(opted_out_at, now()) where id = cid;
  elsif k in ('اشتراك','start') then
    act := 'optin';
    update contacts set opted_out_at = null, consent = true, consent_at = now() where id = cid;
  end if;
  return jsonb_build_object('mid', (select id from messages where wamid = p->>'wamid'), 'contact_id', cid, 'action', act);
end $$;

create or replace function svc_log_reply(p jsonb) returns jsonb
language plpgsql security definer set search_path = offwhite as $$
declare mid bigint; w text := p->>'wamid'; e early_status;
begin
  insert into messages (contact_id, direction, body, wamid, status, sent_by, media)
    values ((p->>'id')::bigint, 'out', p->>'body', w, 'accepted', nullif(p->>'uid','')::uuid, nullif(p->'media', 'null'::jsonb)) returning id into mid;
  update contacts set last_message_at = now() where id = (p->>'id')::bigint;
  delete from early_status where wamid = w returning * into e;
  if e.wamid is not null then
    perform svc_status(jsonb_build_object('wamid', w, 'status', e.status, 'error', e.error)); end if;
  return jsonb_build_object('mid', mid);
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
      select id, direction, body, status, error, created_at, media - 'id' - 'path' as media from messages where contact_id = cid order by id desc limit 100) x))
    from contacts c where c.id = cid);
end $$;

create function svc_media(p jsonb) returns jsonb language sql stable security definer set search_path = offwhite as $$
  select media from messages where id = (p->>'mid')::bigint and media is not null
$$;
create function svc_media_saved(p jsonb) returns jsonb language sql security definer set search_path = offwhite as $$
  update messages set media = media || jsonb_build_object('path', p->>'path') where id = (p->>'mid')::bigint returning 'true'::jsonb
$$;
revoke all on function svc_media(jsonb), svc_media_saved(jsonb) from public, anon, authenticated;
grant execute on function svc_media(jsonb), svc_media_saved(jsonb) to service_role;

insert into storage.buckets (id, name, public, file_size_limit) values ('offwhite-media', 'offwhite-media', false, 20971520);
commit;
