-- =====================================================================
-- Esquema reducido (muestra): varias gasolineras en la misma base de datos,
-- cada una ve solo sus datos gracias a Row Level Security (RLS).
-- Incluye el cálculo del margen diario por coste medio ponderado.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. CONFIGURACIÓN DE CADA GASOLINERA (cliente)
-- ---------------------------------------------------------------------

create table public.gasolineras (
  id                uuid primary key default gen_random_uuid(),
  nombre            text not null,                     -- p. ej. 'Gasolinera Demo'
  portes_por_1000l  numeric(10,2) not null default 0,  -- € por cada 1.000 L transportados
  creado_en         timestamptz not null default now()
);

-- Quién entra en cada gasolinera y con qué perfil
create table public.usuarios_gasolinera (
  gasolinera_id  uuid not null references public.gasolineras(id) on delete cascade,
  user_id        uuid not null references auth.users(id) on delete cascade,
  rol            text not null check (rol in ('pista', 'empleado', 'jefe')),
  primary key (gasolinera_id, user_id)
);

create table public.productos (
  id                   uuid primary key default gen_random_uuid(),
  gasolinera_id        uuid not null references public.gasolineras(id) on delete cascade,
  nombre               text not null,                  -- 'Gasóleo A', 'Gasolina 95'
  iva_pct              numeric(5,2) not null default 21,
  stock_minimo         numeric(12,2),
  coste_inicial_litro  numeric(10,5),                  -- coste del combustible que ya había al empezar
  orden                int not null default 0,
  activo               boolean not null default true,
  unique (gasolinera_id, nombre),
  unique (id, gasolinera_id)
);

create table public.distribuidores (
  id               uuid primary key default gen_random_uuid(),
  gasolinera_id    uuid not null references public.gasolineras(id) on delete cascade,
  nombre           text not null,                       -- 'Distribuidor A' ... 'Distribuidor E'
  compra_conjunta  boolean not null default false,      -- true = hay que comprarle todos los productos juntos
  activo           boolean not null default true,
  unique (gasolinera_id, nombre),
  unique (id, gasolinera_id)
);

-- ---------------------------------------------------------------------
-- 2. DÍA A DÍA
-- Las claves foráneas compuestas (id, gasolinera_id) impiden mezclar
-- un producto de una gasolinera con una venta de otra.
-- ---------------------------------------------------------------------

-- Ventas: una o varias líneas por día y producto (una por cada precio del día)
create table public.ventas (
  id             uuid primary key default gen_random_uuid(),
  gasolinera_id  uuid not null,
  fecha          date not null,
  producto_id    uuid not null,
  litros         numeric(12,2) not null check (litros > 0),
  precio_litro   numeric(10,3) not null check (precio_litro > 0),  -- CON IVA (precio del surtidor)
  creado_por     uuid default auth.uid(),
  creado_en      timestamptz not null default now(),
  foreign key (producto_id, gasolinera_id) references public.productos(id, gasolinera_id)
);

-- Compras: una fila por producto y camión
create table public.compras (
  id                   uuid primary key default gen_random_uuid(),
  gasolinera_id        uuid not null,
  fecha                date not null,
  distribuidor_id      uuid not null,
  producto_id          uuid not null,
  litros               numeric(12,2) not null check (litros > 0),
  precio_litro         numeric(10,5) not null check (precio_litro > 0),  -- SIN IVA y CON impuesto especial
  portes_por_1000l     numeric(10,2) not null default 0,
  descuento_por_1000l  numeric(10,2) not null default 0,                 -- pronto pago
  coste_real_litro     numeric(12,6) generated always as
                         (precio_litro + (portes_por_1000l - descuento_por_1000l) / 1000) stored,
  creado_por           uuid default auth.uid(),
  creado_en            timestamptz not null default now(),
  foreign key (producto_id, gasolinera_id)     references public.productos(id, gasolinera_id),
  foreign key (distribuidor_id, gasolinera_id) references public.distribuidores(id, gasolinera_id)
);

create index on public.ventas  (gasolinera_id, fecha);
create index on public.compras (gasolinera_id, fecha);

-- ---------------------------------------------------------------------
-- 3. SEGURIDAD: cada gasolinera ve solo sus datos
-- ---------------------------------------------------------------------

create function public.es_miembro(g uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from usuarios_gasolinera
                 where gasolinera_id = g and user_id = (select auth.uid()));
$$;

create function public.es_jefe(g uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from usuarios_gasolinera
                 where gasolinera_id = g and user_id = (select auth.uid()) and rol = 'jefe');
$$;

-- Ver compras y márgenes: todos menos el perfil de pista
create function public.es_gestor(g uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from usuarios_gasolinera
                 where gasolinera_id = g and user_id = (select auth.uid()) and rol in ('empleado', 'jefe'));
$$;

alter table public.gasolineras         enable row level security;
alter table public.usuarios_gasolinera enable row level security;
alter table public.productos           enable row level security;
alter table public.distribuidores      enable row level security;
alter table public.ventas              enable row level security;
alter table public.compras             enable row level security;

create policy ver    on public.gasolineras for select to authenticated using (public.es_miembro(id));
create policy editar on public.gasolineras for update to authenticated using (public.es_jefe(id)) with check (public.es_jefe(id));

create policy ver on public.usuarios_gasolinera for select to authenticated
  using (user_id = (select auth.uid()) or public.es_jefe(gasolinera_id));

-- Ajustes: los ven todos los de la gasolinera, los cambia el jefe
create policy ver     on public.productos      for select to authenticated using (public.es_miembro(gasolinera_id));
create policy cambiar on public.productos      for all    to authenticated using (public.es_jefe(gasolinera_id)) with check (public.es_jefe(gasolinera_id));
create policy ver     on public.distribuidores for select to authenticated using (public.es_gestor(gasolinera_id));
create policy cambiar on public.distribuidores for all    to authenticated using (public.es_jefe(gasolinera_id)) with check (public.es_jefe(gasolinera_id));

-- Ventas: cualquiera de la gasolinera (también pista) cierra el día
create policy todo on public.ventas  for all to authenticated
  using (public.es_miembro(gasolinera_id)) with check (public.es_miembro(gasolinera_id));
-- Compras: solo encargado y jefe
create policy todo on public.compras for all to authenticated
  using (public.es_gestor(gasolinera_id)) with check (public.es_gestor(gasolinera_id));

grant usage on schema public to authenticated;
grant select, update                 on public.gasolineras         to authenticated;
grant select                         on public.usuarios_gasolinera to authenticated;
grant select, insert, update, delete on public.productos, public.distribuidores,
                                        public.ventas, public.compras to authenticated;

-- ---------------------------------------------------------------------
-- 4. MARGEN DIARIO POR COSTE MEDIO PONDERADO
-- Base común para comparar: SIN IVA y CON impuesto especial.
--   Venta sin IVA = precio surtidor / (1 + IVA)
--   Coste real    = precio compra + portes − pronto pago
--   Coste medio   = media ponderada del combustible que hay en stock
-- Orden de cada día: 1º compras, 2º ventas.
-- (La versión real también aplica las mediciones de tanques y las mermas.)
-- ---------------------------------------------------------------------

create function public.margen_diario(p_gasolinera uuid, p_desde date, p_hasta date)
returns table (
  fecha              date,
  producto           text,
  litros_vendidos    numeric,
  facturado_sin_iva  numeric,
  coste_medio_litro  numeric,
  margen             numeric,
  stock_final        numeric
)
language plpgsql stable security invoker set search_path = public as $$
#variable_conflict use_column
declare
  p        record;
  d        record;
  v_stock  numeric;
  v_coste  numeric;
  v_sin_iva numeric;
begin
  if not public.es_gestor(p_gasolinera) then
    raise exception 'No tienes acceso a esta gasolinera';
  end if;

  for p in
    select pr.id, pr.nombre, pr.iva_pct, pr.coste_inicial_litro
    from productos pr where pr.gasolinera_id = p_gasolinera
    order by pr.orden, pr.nombre
  loop
    v_stock := 0;
    v_coste := coalesce(p.coste_inicial_litro, 0);

    for d in
      with dias as (
        select c.fecha as dia from compras c where c.producto_id = p.id
        union
        select v.fecha from ventas v where v.producto_id = p.id
      )
      select dias.dia,
        coalesce((select sum(c.litros)                    from compras c where c.producto_id = p.id and c.fecha = dias.dia), 0) as l_comp,
        coalesce((select sum(c.litros * c.coste_real_litro) from compras c where c.producto_id = p.id and c.fecha = dias.dia), 0) as imp_comp,
        coalesce((select sum(v.litros)                    from ventas v  where v.producto_id = p.id and v.fecha = dias.dia), 0) as l_vend,
        coalesce((select sum(v.litros * v.precio_litro)   from ventas v  where v.producto_id = p.id and v.fecha = dias.dia), 0) as fact
      from dias
      where dias.dia <= p_hasta
      order by dias.dia
    loop
      -- 1º compras: el combustible nuevo se mezcla con el que ya había
      if d.l_comp > 0 then
        v_coste := case when v_stock > 0
                        then (v_stock * v_coste + d.imp_comp) / (v_stock + d.l_comp)
                        else d.imp_comp / d.l_comp end;
        v_stock := v_stock + d.l_comp;
      end if;

      -- 2º ventas
      v_stock := v_stock - d.l_vend;

      if d.dia >= p_desde then
        v_sin_iva         := d.fact / (1 + p.iva_pct / 100);
        fecha             := d.dia;
        producto          := p.nombre;
        litros_vendidos   := d.l_vend;
        facturado_sin_iva := round(v_sin_iva, 2);
        coste_medio_litro := round(v_coste, 5);
        margen            := round(v_sin_iva - d.l_vend * v_coste, 2);
        stock_final       := v_stock;
        return next;
      end if;
    end loop;
  end loop;
end $$;

revoke execute on function public.es_miembro(uuid), public.es_jefe(uuid), public.es_gestor(uuid),
  public.margen_diario(uuid, date, date) from public, anon;
grant execute on function public.es_miembro(uuid), public.es_jefe(uuid), public.es_gestor(uuid),
  public.margen_diario(uuid, date, date) to authenticated;

-- Ejemplo de uso desde la app (con la sesión del usuario):
--   select * from public.margen_diario('<id de la gasolinera>', '2026-01-01', '2026-01-31');
