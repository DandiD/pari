-- Pari: notifiche push quando qualcuno aggiunge una spesa
-- Ogni dispositivo che attiva le notifiche in un gruppo registra qui la sua iscrizione Web Push, legata al membro
-- che ha scelto con "Tu sei". Quando una spesa nuova viene salvata, la pagina chiama la funzione pari-push, che
-- avvisa i membri coinvolti (chi ha pagato e chi la divide), tranne chi l'ha appena inserita.
--
-- Le tabelle, come le altre, non sono leggibili da anon: la pagina passa dalle funzioni qui sotto,
-- la funzione pari-push legge con la service_role key.

create table if not exists public.push_subs (
  group_id    text not null references public.groups(id) on delete cascade,
  endpoint    text not null check (char_length(endpoint) between 20 and 1000 and endpoint like 'https://%'),
  member_id   text not null check (char_length(member_id) between 4 and 40),
  p256dh      text not null check (char_length(p256dh) between 20 and 200),
  auth        text not null check (char_length(auth) between 8 and 100),
  author_hash text,
  created_at  timestamptz not null default now(),
  primary key (group_id, endpoint)
);
create index if not exists push_subs_member on public.push_subs (group_id, member_id);

-- Una spesa si notifica una volta sola, anche se la pagina chiama pari-push più volte
create table if not exists public.push_sent (
  group_id   text not null references public.groups(id) on delete cascade,
  expense_id text not null,
  sent_at    timestamptz not null default now(),
  primary key (group_id, expense_id)
);

alter table public.push_subs enable row level security;
alter table public.push_sent enable row level security;
revoke all on public.push_subs, public.push_sent from anon, authenticated;

-- Quando è stata creata una spesa: pari-push notifica solo quelle appena inserite.
-- Le spese che esistevano già restano senza data e non vengono mai notificate.
alter table public.expenses add column if not exists created_at timestamptz;
alter table public.expenses alter column created_at set default now();

-- Iscrive (o aggiorna) questo dispositivo alle notifiche del gruppo per p_member.
-- p_sub è la PushSubscription del browser in JSON: { endpoint, keys: { p256dh, auth } }
create or replace function public.pari_push_subscribe(p_group text, p_member text, p_sub jsonb,
  p_token text default null, p_author text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_members jsonb;
begin
  perform pari_private.check_access(p_group, p_token);
  select members into v_members from public.groups where id = p_group;
  if not exists (select 1 from jsonb_array_elements(v_members) m where m->>'id' = p_member) then
    raise exception 'invalid_member';
  end if;
  if jsonb_typeof(p_sub) <> 'object' or jsonb_typeof(p_sub->'keys') <> 'object' then raise exception 'invalid_sub'; end if;
  if (select count(*) from public.push_subs where group_id = p_group) >= 200
     and not exists (select 1 from public.push_subs where group_id = p_group and endpoint = p_sub->>'endpoint') then
    raise exception 'too_many_subs';
  end if;
  insert into public.push_subs (group_id, endpoint, member_id, p256dh, auth, author_hash)
  values (p_group, p_sub->>'endpoint', p_member, p_sub->'keys'->>'p256dh', p_sub->'keys'->>'auth',
          case when p_author is null or char_length(p_author) < 20 then null
               else pari_private.author_hash(p_group, p_author) end)
  on conflict (group_id, endpoint) do update
    set member_id = excluded.member_id, p256dh = excluded.p256dh, auth = excluded.auth,
        author_hash = excluded.author_hash, created_at = now();
exception when check_violation or not_null_violation then
  raise exception 'invalid_sub';
end;
$$;

-- Toglie l'iscrizione di questo dispositivo dal gruppo (p_group null: da tutti i gruppi).
-- Basta conoscere l'endpoint, che è segreto e lo ha solo il browser che si è iscritto.
create or replace function public.pari_push_unsubscribe(p_group text, p_endpoint text)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.push_subs where endpoint = p_endpoint and (p_group is null or group_id = p_group);
$$;

revoke execute on function public.pari_push_subscribe(text, text, jsonb, text, text),
  public.pari_push_unsubscribe(text, text) from public;
grant execute on function public.pari_push_subscribe(text, text, jsonb, text, text),
  public.pari_push_unsubscribe(text, text) to anon, authenticated;
