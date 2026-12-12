-- Pari: le carte di ciascuno, con la commissione della sua banca sul cambio.
-- Stanno in groups.cards: { "<id membro>": { "l": [ { "id", "n": nome, "f": commissione % } ], "cash": true|false, "by": hash } }
-- "cash" = paga solo in contanti. La prima carta della lista è quella proposta nelle spese.
-- Come metodi di pagamento e avatar: le carte di un membro le cambia il dispositivo che le ha scritte
-- per primo o l'amministratore del gruppo, e una funzione a parte tocca solo quel membro, così due persone
-- che si configurano nello stesso momento non si sovrascrivono.

alter table public.groups add column if not exists cards jsonb not null default '{}'::jsonb;

create or replace function public.pari_set_cards(p_group text, p_member text, p_cards jsonb, p_cash boolean default false,
  p_token text default null, p_author text default null, p_admin text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  g public.groups;
  v_old jsonb; v_by text; v_admin_ok boolean;
  v_list jsonb := '[]'::jsonb;
  c jsonb; v_id text; v_n text; v_f numeric;
begin
  perform pari_private.check_access(p_group, p_token);
  select * into g from public.groups where id = p_group for update;
  if not exists (select 1 from jsonb_array_elements(g.members) m where m->>'id' = p_member) then
    raise exception 'invalid_member';
  end if;
  if p_author is null or char_length(p_author) < 20 then raise exception 'invalid_author'; end if;
  v_by := pari_private.author_hash(p_group, p_author);
  v_admin_ok := g.admin_hash is not null and p_admin is not null
                and encode(extensions.digest(p_admin, 'sha256'), 'hex') = g.admin_hash;
  v_old := g.cards -> p_member;
  if v_old is not null and v_old->>'by' is not null and v_old->>'by' <> v_by and not v_admin_ok then
    raise exception 'not_author';
  end if;

  if p_cards is null or jsonb_typeof(p_cards) <> 'array' or jsonb_array_length(p_cards) > 8 then
    raise exception 'invalid_cards';
  end if;
  for c in select * from jsonb_array_elements(p_cards) loop
    if jsonb_typeof(c) <> 'object' then raise exception 'invalid_cards'; end if;
    v_id := c->>'id'; v_n := trim(coalesce(c->>'n', ''));
    if v_id is null or v_id !~ '^[A-Za-z0-9]{2,20}$' or char_length(v_n) not between 1 and 30 then
      raise exception 'invalid_cards';
    end if;
    v_f := coalesce((c->>'f')::numeric, 0);
    if v_f < 0 or v_f >= 10 then raise exception 'invalid_cards'; end if;
    v_list := v_list || jsonb_build_array(jsonb_build_object('id', v_id, 'n', v_n, 'f', round(v_f, 2)));
  end loop;

  if jsonb_array_length(v_list) = 0 and not coalesce(p_cash, false) then
    update public.groups set cards = cards - p_member, updated_at = now() where id = p_group;
    return;
  end if;
  update public.groups
     set cards = jsonb_set(cards, array[p_member],
                           jsonb_build_object('l', v_list, 'cash', coalesce(p_cash, false), 'by', coalesce(v_old->>'by', v_by))),
         updated_at = now()
   where id = p_group;
end;
$$;

-- pari_get: come in 20261211000000_avatar.sql, più le carte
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
      'pay', g.pay, 'currency', g.currency, 'avatars', g.avatars, 'cards', g.cards,
      'updatedAt', (extract(epoch from g.updated_at) * 1000)::bigint),
    'expenses', coalesce(
      (select jsonb_agg(e.body || jsonb_build_object('id', e.id, 'author', e.author_hash))
         from public.expenses e where e.group_id = g.id), '[]'::jsonb));
end;
$$;

revoke execute on function public.pari_set_cards(text, text, jsonb, boolean, text, text, text),
  public.pari_get(text, text) from public;
grant execute on function public.pari_set_cards(text, text, jsonb, boolean, text, text, text),
  public.pari_get(text, text) to anon, authenticated;
