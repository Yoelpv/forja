
-- Panel del dueño de Forja: ver entrenadores, marcar pagos y pausar cuentas.
create table if not exists public.admins (user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.admins enable row level security;
revoke all on public.admins from anon, authenticated;
create or replace function public.es_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid())
$$;
create or replace function public.admin_lista()
returns table (id uuid, correo text, activo boolean, pagado_hasta date, creado timestamptz, clientes bigint, marca text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  return query
    select t.id, u.email::text, t.activo, t.pagado_hasta, t.creado,
      (select count(*) from docs d where d.tenant = t.id and d.path ~ '^clients/[^/]+$'),
      (select d.data->>'name' from docs d where d.tenant = t.id and d.path = 'config/brand')
    from tenants t join auth.users u on u.id = t.owner order by t.creado;
end $$;
create or replace function public.admin_guardar(p_id uuid, p_activo boolean, p_pagado date) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.es_admin() then raise exception 'Solo el administrador'; end if;
  update tenants set activo = p_activo, pagado_hasta = p_pagado where tenants.id = p_id;
end $$;
revoke all on function public.es_admin(), public.admin_lista(), public.admin_guardar(uuid, boolean, date) from public, anon;
grant execute on function public.es_admin(), public.admin_lista(), public.admin_guardar(uuid, boolean, date) to authenticated;
-- El primer entrenador registrado (el dueño) es el administrador.
insert into public.admins select owner from public.tenants order by creado limit 1 on conflict do nothing;
