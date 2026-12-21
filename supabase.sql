-- Forja: base de datos. Pegar entero en Supabase > SQL Editor > Run. Se puede ejecutar más de una vez.

create table if not exists public.tenants (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null unique references auth.users(id) on delete cascade,
  activo boolean not null default true,      -- ponlo en false para pausar a un entrenador que no paga
  pagado_hasta date,                          -- control tuyo de mensualidades
  creado timestamptz not null default now()
);
create table if not exists public.docs (
  tenant uuid not null references public.tenants(id) on delete cascade,
  path text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (tenant, path)
);
create index if not exists docs_code on public.docs ((data->>'code')) where data ? 'code';
create table if not exists public.members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  tenant uuid not null references public.tenants(id) on delete cascade,
  client_id text not null
);

alter table public.tenants enable row level security;
alter table public.docs enable row level security;
alter table public.members enable row level security;

-- ¿Es el entrenador dueño de esta cuenta, y está activa?
create or replace function public.es_dueno(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tenants where id = t and owner = auth.uid() and activo)
$$;
-- Si quien entra es un cliente de esta cuenta, devuelve su id de cliente.
create or replace function public.mi_cliente(t uuid) returns text
language sql stable security definer set search_path = public as $$
  select m.client_id from members m join tenants x on x.id = m.tenant
  where m.user_id = auth.uid() and m.tenant = t and x.activo
$$;

drop policy if exists t_sel on public.tenants;
create policy t_sel on public.tenants for select to authenticated
  using (owner = auth.uid() or id in (select tenant from public.members where user_id = auth.uid()));

drop policy if exists m_sel on public.members;
create policy m_sel on public.members for select to authenticated using (user_id = auth.uid());

drop policy if exists d_sel on public.docs;
create policy d_sel on public.docs for select to authenticated using (
  public.es_dueno(tenant)
  or (public.mi_cliente(tenant) is not null and (
       path = 'clients/' || public.mi_cliente(tenant)
    or left(path, length('clients/' || public.mi_cliente(tenant)) + 1) = 'clients/' || public.mi_cliente(tenant) || '/'
    or left(path, 7) = 'config/' or left(path, 8) = 'library/'))
);
drop policy if exists d_own_ins on public.docs;
create policy d_own_ins on public.docs for insert to authenticated with check (public.es_dueno(tenant));
drop policy if exists d_own_upd on public.docs;
create policy d_own_upd on public.docs for update to authenticated using (public.es_dueno(tenant)) with check (public.es_dueno(tenant));
drop policy if exists d_own_del on public.docs;
create policy d_own_del on public.docs for delete to authenticated using (public.es_dueno(tenant));

-- El cliente solo escribe sus pesajes, sus sesiones y las marcas de su dieta.
create or replace function public.ruta_de_cliente(t uuid, p text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.mi_cliente(t) is not null and (
       left(p, length('clients/' || public.mi_cliente(t) || '/weighins/')) = 'clients/' || public.mi_cliente(t) || '/weighins/'
    or left(p, length('clients/' || public.mi_cliente(t) || '/logs/'))     = 'clients/' || public.mi_cliente(t) || '/logs/'
    or left(p, length('clients/' || public.mi_cliente(t) || '/diet/'))     = 'clients/' || public.mi_cliente(t) || '/diet/')
$$;
drop policy if exists d_cli_ins on public.docs;
create policy d_cli_ins on public.docs for insert to authenticated with check (public.ruta_de_cliente(tenant, path));
drop policy if exists d_cli_upd on public.docs;
create policy d_cli_upd on public.docs for update to authenticated using (public.ruta_de_cliente(tenant, path)) with check (public.ruta_de_cliente(tenant, path));

-- El entrenador abre (o crea la primera vez) su cuenta.
create or replace function public.mi_cuenta() returns public.tenants
language plpgsql security definer set search_path = public as $$
declare t public.tenants;
begin
  if auth.uid() is null or coalesce((auth.jwt()->>'is_anonymous')::boolean, false) then
    raise exception 'Solo un entrenador con cuenta puede abrir un espacio';
  end if;
  select * into t from tenants where owner = auth.uid();
  if not found then insert into tenants (owner) values (auth.uid()) returning * into t; end if;
  return t;
end $$;

-- El cliente canjea el código de su enlace.
create or replace function public.canjear(codigo text) returns public.members
language plpgsql security definer set search_path = public as $$
declare d public.docs; m public.members;
begin
  if auth.uid() is null then raise exception 'Sin sesión'; end if;
  select * into d from docs where path ~ '^clients/[^/]+$' and data->>'code' = upper(trim(codigo)) limit 1;
  if not found then raise exception 'Código no válido'; end if;
  insert into members (user_id, tenant, client_id) values (auth.uid(), d.tenant, split_part(d.path, '/', 2))
  on conflict (user_id) do update set tenant = excluded.tenant, client_id = excluded.client_id
  returning * into m;
  return m;
end $$;

-- Permisos de la API: solo usuarios con sesión, y siempre filtrados por las reglas de arriba.
revoke all on public.tenants, public.docs, public.members from anon;
grant select on public.tenants, public.members to authenticated;
grant select, insert, update, delete on public.docs to authenticated;
grant execute on function public.es_dueno(uuid), public.mi_cliente(uuid), public.ruta_de_cliente(uuid, text) to authenticated;

revoke all on function public.mi_cuenta() from public, anon;
revoke all on function public.canjear(text) from public, anon;
grant execute on function public.mi_cuenta() to authenticated;
grant execute on function public.canjear(text) to authenticated;

-- Vídeos y logos: lectura pública, subida solo del entrenador a su carpeta.
insert into storage.buckets (id, name, public) values ('media', 'media', true) on conflict (id) do nothing;
drop policy if exists media_ins on storage.objects;
create policy media_ins on storage.objects for insert to authenticated with check (
  bucket_id = 'media' and (storage.foldername(name))[1] in (select id::text from public.tenants where owner = auth.uid() and activo));
