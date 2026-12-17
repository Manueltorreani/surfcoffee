-- Delivery en dos turnos: 9:00 a 13:00 y 17:00 a 20:00 (diciembre 2026).
-- Pegar en Supabase → SQL Editor → Run. Se puede correr de nuevo sin problema.
-- Incluye los campos de la promo por si ese SQL todavía no se corrió.
-- Después se cambian desde Panel → Ajustes → Horario de delivery.

alter table public.settings add column if not exists delivery_from2 text;
alter table public.settings add column if not exists delivery_to2 text;
alter table public.settings add column if not exists delivery_min int not null default 0;
alter table public.settings add column if not exists promo_pct int not null default 0;
alter table public.settings add column if not exists promo_text text;
alter table public.settings add column if not exists promo_until date;

update public.settings set
  delivery_from = '09:00', delivery_to = '13:00',
  delivery_from2 = '17:00', delivery_to2 = '20:00'
where id = 1;

create or replace function public.place_order(p_items jsonb, p_street text, p_num int, p_piso text, p_note text)
returns bigint language plpgsql security definer set search_path = public as $$
declare
  cid uuid := my_customer_id();
  s settings%rowtype;
  st jsonb; it jsonb; m menu_items%rowtype;
  items jsonb := '[]'; sub bigint := 0; q int;
  now_ar timestamp := (now() at time zone 'America/Argentina/Buenos_Aires');
  dow int := extract(dow from now_ar); mins int := extract(hour from now_ar)*60 + extract(minute from now_ar);
  f int; t int; open_now boolean; mid bigint;
  pct int := 0; dto bigint := 0;
begin
  if cid is null then raise exception 'NOT_LOGGED_IN'; end if;
  select * into s from settings where id = 1;
  -- horario
  if not s.delivery_open then raise exception 'DELIVERY_CLOSED'; end if;
  f := split_part(s.delivery_from,':',1)::int*60 + split_part(s.delivery_from,':',2)::int;
  t := split_part(s.delivery_to,':',1)::int*60 + split_part(s.delivery_to,':',2)::int;
  open_now := case when f <= t then dow = any(s.delivery_days) and mins >= f and mins < t
                   else (dow = any(s.delivery_days) and mins >= f) or (((dow+6)%7) = any(s.delivery_days) and mins < t) end;
  -- segundo turno (opcional, mismo día)
  if not open_now and nullif(s.delivery_from2,'') is not null and nullif(s.delivery_to2,'') is not null then
    f := split_part(s.delivery_from2,':',1)::int*60 + split_part(s.delivery_from2,':',2)::int;
    t := split_part(s.delivery_to2,':',1)::int*60 + split_part(s.delivery_to2,':',2)::int;
    open_now := dow = any(s.delivery_days) and mins >= f and mins < t;
  end if;
  if not open_now then raise exception 'DELIVERY_CLOSED'; end if;
  -- zona
  select e.v into st from jsonb_array_elements(s.zone_h || s.zone_v) as e(v) where e.v->>'name' = p_street limit 1;
  if st is null or p_num is null or p_num <= 0
     or (st->>'min' is not null and p_num < (st->>'min')::int)
     or (st->>'max' is not null and p_num > (st->>'max')::int) then
    raise exception 'OUT_OF_ZONE';
  end if;
  -- productos con precios de la base
  for it in select * from jsonb_array_elements(p_items) loop
    q := greatest(1, least(50, coalesce((it->>'qty')::int,1)));
    select * into m from menu_items where id = (it->>'id')::uuid and available;
    if found then
      items := items || jsonb_build_object('name', m.name, 'price', m.price, 'qty', q);
      sub := sub + m.price * q;
    end if;
  end loop;
  if jsonb_array_length(items) = 0 then raise exception 'EMPTY_ORDER'; end if;
  -- pedido mínimo (sobre los productos, antes del descuento)
  if coalesce(s.delivery_min,0) > 0 and sub < s.delivery_min then raise exception 'MIN_ORDER'; end if;
  -- promo vigente
  if coalesce(s.promo_pct,0) > 0 and (s.promo_until is null or now_ar::date <= s.promo_until) then
    pct := least(s.promo_pct, 90);
    dto := round(sub * pct / 100.0);
  end if;
  insert into messages (customer_id, sender, type, status, order_data)
  values (cid, 'cliente', 'order', 'nuevo', jsonb_build_object(
    'items', items, 'subtotal', sub, 'descuento', dto, 'promo_pct', pct,
    'envio', s.delivery_fee, 'total', sub - dto + s.delivery_fee,
    'address', p_street || ' ' || p_num || coalesce(nullif(', ' || trim(p_piso), ', '), ''),
    'note', coalesce(p_note,'')))
  returning id into mid;
  update customers set address = jsonb_build_object('street', p_street, 'num', p_num, 'piso', coalesce(p_piso,'')) where id = cid;
  return mid;
end $$;

revoke all on function public.place_order(jsonb,text,int,text,text) from public, anon;
grant execute on function public.place_order(jsonb,text,int,text,text) to authenticated;
