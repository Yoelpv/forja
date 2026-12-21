-- Prueba de aislamiento entre entrenadores. Crea un entrenador B ficticio, intenta cruzar datos con A
-- y termina SIEMPRE con un error que contiene los resultados: así todo se deshace y no queda nada creado.
do $$
declare a uuid; b uuid := gen_random_uuid(); ta uuid; tb uuid; n int; res text[] := '{}';
begin
  select owner, id into a, ta from public.tenants order by creado limit 1;
  insert into auth.users (id, instance_id, aud, role, email)
    values (b, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'prueba-aislamiento@forja.invalid');
  insert into public.tenants (owner) values (b) returning id into tb;
  insert into public.docs (tenant, path, data) values (tb, 'clients/zz', '{"name":"Cliente de B"}');

  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  select count(*) into n from public.docs where tenant = ta;  res := res || ('1) B ve datos de A (debe ser 0): ' || n);
  select count(*) into n from public.docs;                    res := res || ('2) B ve en total (debe ser 1): ' || n);
  select count(*) into n from public.tenants;                 res := res || ('3) B ve cuentas (debe ser 1): ' || n);
  begin insert into public.docs (tenant, path, data) values (ta, 'clients/hack', '{}');
        res := array_append(res, '4) B escribe en A: PERMITIDO (MAL)'::text);
  exception when others then res := array_append(res, '4) B escribe en A: RECHAZADO'::text); end;
  update public.docs set data = '{"name":"hack"}' where tenant = ta; get diagnostics n = row_count;
        res := res || ('5) B modifica datos de A, filas (debe ser 0): ' || n);
  delete from public.docs where tenant = ta; get diagnostics n = row_count;
        res := res || ('6) B borra datos de A, filas (debe ser 0): ' || n);
  begin insert into storage.objects (bucket_id, name, owner) values ('media', ta::text || '/hack.png', b);
        res := array_append(res, '7) B sube archivo a carpeta de A: PERMITIDO (MAL)'::text);
  exception when others then res := array_append(res, '7) B sube archivo a carpeta de A: RECHAZADO'::text); end;
  begin insert into storage.objects (bucket_id, name, owner) values ('media', tb::text || '/ok.png', b);
        res := array_append(res, '8) B sube archivo a su carpeta: PERMITIDO'::text);
  exception when others then res := res || ('8) B sube archivo a su carpeta: RECHAZADO (MAL) ' || sqlerrm); end;
  begin perform public.admin_lista(); res := array_append(res, '9) B abre el panel del dueño: PERMITIDO (MAL)'::text);
  exception when others then res := array_append(res, '9) B abre el panel del dueño: RECHAZADO'::text); end;

  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  select count(*) into n from public.docs where tenant = tb;  res := res || ('10) A ve datos de B (debe ser 0): ' || n);
  select count(*) into n from public.docs where tenant = ta;  res := res || ('11) A ve sus datos (mas de 0): ' || n);
  select count(*) into n from public.admin_lista();           res := res || ('12) A abre el panel y ve entrenadores (debe ser 2): ' || n);
  perform public.admin_guardar(tb, false, null);

  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  select count(*) into n from public.docs;                    res := res || ('13) B pausado por A ve datos (debe ser 0): ' || n);

  perform set_config('role', 'postgres', true);
  raise exception 'RESULTADOS -> %', array_to_string(res, ' || ');
end $$;
