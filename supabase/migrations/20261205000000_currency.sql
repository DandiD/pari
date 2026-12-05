-- Pari: ogni gruppo ha la sua valuta (euro se non scelta).
-- Gli importi restano interi nell'unità più piccola della valuta: centesimi per euro, dollaro, baht…;
-- unità intere per le valute senza decimali (won, yen, dong, rupia indonesiana, dollaro taiwanese).
-- Per questo, se il gruppo ha già spese, non si può passare tra valute con decimali diversi:
-- 15000 won diventerebbero 150,00 euro.

alter table public.groups add column if not exists currency text not null default 'EUR';

do $$ begin
  alter table public.groups add constraint groups_currency_check check (currency ~ '^[A-Z]{3}$');
exception when duplicate_object then null; end $$;

create or replace function pari_private.currency_digits(p_currency text)
returns int
language sql
immutable
set search_path = ''
as $$
  select case when p_currency in ('KRW','JPY','VND','IDR','TWD') then 0 else 2 end;
$$;

-- La firma cambia (nuovo parametro p_currency): la vecchia va tolta, altrimenti le chiamate senza
-- p_currency troverebbero due funzioni e Postgres non saprebbe quale usare.
drop function if exists public.pari_save_group(text, text, jsonb, boolean, text, text);

-- p_currency null: alla creazione euro, in modifica resta quella che c'è
create or replace function public.pari_save_group(p_group text, p_name text, p_members jsonb, p_example boolean default false,
  p_token text default null, p_admin text default null, p_currency text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old text;
begin
  if p_group is null or char_length(p_group) < 20 then raise exception 'invalid_group'; end if;
  if jsonb_typeof(p_members) <> 'array' then raise exception 'invalid_members'; end if;
  if exists (select 1 from jsonb_array_elements(p_members) m
             where jsonb_typeof(m) <> 'object'
                or char_length(coalesce(m->>'id','')) not between 4 and 40
                or char_length(coalesce(m->>'name','')) > 40) then
    raise exception 'invalid_members';
  end if;
  if p_admin is not null and char_length(p_admin) < 20 then raise exception 'invalid_admin'; end if;
  if p_currency is not null and p_currency !~ '^[A-Z]{3}$' then raise exception 'invalid_currency'; end if;
  if exists (select 1 from public.groups where id = p_group) then
    perform pari_private.check_access(p_group, p_token);
    select currency into v_old from public.groups where id = p_group for update;
    if p_currency is not null and p_currency <> v_old
       and pari_private.currency_digits(p_currency) <> pari_private.currency_digits(v_old)
       and exists (select 1 from public.expenses where group_id = p_group) then
      raise exception 'currency_locked';
    end if;
    update public.groups set name = trim(p_name), members = p_members, currency = coalesce(p_currency, currency),
      updated_at = now() where id = p_group;
  else
    insert into public.groups (id, name, members, example, admin_hash, currency)
    values (p_group, trim(p_name), p_members, coalesce(p_example, false),
            case when p_admin is null then null else encode(extensions.digest(p_admin, 'sha256'), 'hex') end,
            coalesce(p_currency, 'EUR'));
  end if;
end;
$$;

create or replace function public.pari_get(p_group text, p_token text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare g public.groups;
begin
  select * into g from public.groups where id = p_group;
  if not found then return null; end if;
  if g.pass_hash is not null and (p_token is null or p_token <> pari_private.token(g.id, g.pass_hash)) then
    return jsonb_build_object('locked', true, 'name', g.name);
  end if;
  return jsonb_build_object(
    'group', jsonb_build_object(
      'id', g.id, 'name', g.name, 'members', g.members, 'example', g.example,
      'private', g.pass_hash is not null, 'hasAdmin', g.admin_hash is not null,
      'pay', g.pay, 'currency', g.currency,
      'updatedAt', (extract(epoch from g.updated_at) * 1000)::bigint),
    'expenses', coalesce(
      (select jsonb_agg(e.body || jsonb_build_object('id', e.id, 'author', e.author_hash))
         from public.expenses e where e.group_id = g.id), '[]'::jsonb));
end;
$$;

revoke execute on function public.pari_save_group(text, text, jsonb, boolean, text, text, text),
  public.pari_get(text, text) from public;
revoke execute on function pari_private.currency_digits(text) from public;
grant execute on function public.pari_save_group(text, text, jsonb, boolean, text, text, text),
  public.pari_get(text, text) to anon, authenticated;
