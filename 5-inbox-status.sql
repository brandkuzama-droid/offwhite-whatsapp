-- حالة آخر رسالة في قائمة المحادثات
begin;
set local search_path = offwhite;
create or replace function inbox(p jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path = offwhite as $$
begin
  perform need_chat();
  return (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from (
    select c.id, c.name, c.phone, c.unread, c.last_message_at, c.opted_out_at,
      left(m.body, 80) preview, m.direction last_dir, m.status last_status
    from contacts c left join lateral (select body, direction, status from messages where contact_id = c.id order by id desc limit 1) m on true where c.last_inbound_at is not null or c.started_at is not null
    order by c.last_message_at desc limit 100) x);
end $$;
commit;
