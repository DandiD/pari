-- Pari: avatar del profilo (Avataaars). Ognuno cambia solo il suo.
-- Gli avatar stanno in groups.avatars: { "<id membro>": { "s": seed, "by": hash di chi l'ha scelto } }.
-- Dal seed la pagina disegna sempre lo stesso avatar: nel database non entra nessuna immagine.
-- Come per i metodi di pagamento, l'avatar di un membro lo cambia solo il dispositivo che l'ha scelto
-- per primo (stessa chiave che firma le spese) o l'amministratore del gruppo.
-- Non passa da pari_save_group: lì nessuno può toccare l'avatar degli altri.

alter table public.groups add column if not exists avatars jsonb not null default '{}'::jsonb;

-- Salva (p_seed) o toglie (p_seed null) l'avatar di p_member
create or replace function public.pari_set_avatar(p_group text, p_member text, p_seed text,
  p_token text default null, p_author text default null, p_admin text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  g public.groups;
  v_old jsonb; v_by text; v_admin_ok boolean;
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
  v_old := g.avatars -> p_member;
  if v_old is not null and v_old->>'by' is not null and v_old->>'by' <> v_by and not v_admin_ok then
    raise exception 'not_author';
  end if;

  if p_seed is null then
    update public.groups set avatars = avatars - p_member, updated_at = now() where id = p_group;
    return;
  end if;
  if p_seed !~ '^[A-Za-z0-9-]{1,40}$' then raise exception 'invalid_avatar'; end if;
  -- Chi l'ha scelto per primo resta il proprietario, anche quando lo cambia l'amministratore
  update public.groups
     set avatars = jsonb_set(avatars, array[p_member],
                             jsonb_build_object('s', p_seed, 'by', coalesce(v_old->>'by', v_by))),
         updated_at = now()
   where id = p_group;
end;
$$;

-- pari_get: come in 20261205000000_currency.sql, più gli avatar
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
      'pay', g.pay, 'currency', g.currency, 'avatars', g.avatars,
      'updatedAt', (extract(epoch from g.updated_at) * 1000)::bigint),
    'expenses', coalesce(
      (select jsonb_agg(e.body || jsonb_build_object('id', e.id, 'author', e.author_hash))
         from public.expenses e where e.group_id = g.id), '[]'::jsonb));
end;
$$;

-- pari_list: come in 20261025000000_member_count.sql, più gli avatar dei gruppi senza password
create or replace function public.pari_list()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', g.id, 'name', g.name, 'private', g.pass_hash is not null, 'hasAdmin', g.admin_hash is not null,
      'members', case when g.pass_hash is null then g.members else '[]'::jsonb end,
      'avatars', case when g.pass_hash is null then g.avatars else '{}'::jsonb end,
      'memberCount', jsonb_array_length(g.members),
      'updatedAt', (extract(epoch from g.updated_at) * 1000)::bigint)
    order by g.updated_at desc), '[]'::jsonb)
  from public.groups g
  where not g.example;
$$;

revoke execute on function public.pari_set_avatar(text, text, text, text, text, text),
  public.pari_get(text, text), public.pari_list() from public;
grant execute on function public.pari_set_avatar(text, text, text, text, text, text),
  public.pari_get(text, text), public.pari_list() to anon, authenticated;
