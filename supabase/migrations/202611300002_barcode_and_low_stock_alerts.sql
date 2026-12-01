-- Barcode scanning and low-stock alerts are shared inventory capabilities for every industry.
insert into public.industry_module_types(business_type_id,module_id)
select bt.id,im.id
from public.business_types bt
cross join public.industry_modules im
where im.id in ('barcode','low_stock')
on conflict do nothing;

insert into public.business_modules(business_id,module_id,enabled,enabled_by)
select b.id,features.module_id,
  case when features.module_id='low_stock' then b.inventory_enabled else true end,
  b.created_by
from public.businesses b
cross join (values('barcode'::text),('low_stock'::text)) as features(module_id)
on conflict (business_id,module_id) do nothing;

create table public.product_low_stock_alerts (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  product_id uuid not null,
  current_quantity numeric(14,3) not null,
  minimum_quantity numeric(14,3) not null check (minimum_quantity >= 0),
  suggested_quantity numeric(14,3) not null check (suggested_quantity >= 0),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  foreign key (business_id,product_id) references public.products(business_id,id) on delete cascade
);
create unique index one_active_low_stock_alert_per_product
  on public.product_low_stock_alerts(business_id,product_id) where resolved_at is null;
create index product_low_stock_alerts_business_created_idx
  on public.product_low_stock_alerts(business_id,created_at desc) where resolved_at is null;

alter table public.product_low_stock_alerts enable row level security;
create policy "business members read low stock alerts" on public.product_low_stock_alerts
for select to authenticated using(public.is_business_member(business_id));
grant select on public.product_low_stock_alerts to authenticated;

create or replace function public.update_product_low_stock_state(p_business_id uuid,p_product_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare minimum_quantity numeric(14,3); current_quantity numeric(14,3);
begin
  select p.min_stock into minimum_quantity
  from public.products p
  where p.business_id=p_business_id and p.id=p_product_id and p.archived_at is null
  for update;
  if not found then raise exception 'Product not found'; end if;
  select coalesce(sum(sm.quantity_delta),0)::numeric(14,3) into current_quantity
  from public.stock_movements sm
  where sm.business_id=p_business_id and sm.product_id=p_product_id;

  if not exists(
    select 1 from public.business_modules bm
    where bm.business_id=p_business_id and bm.module_id in ('inventory','low_stock') and bm.enabled
    group by bm.business_id having count(*)=2
  ) then
    update public.product_low_stock_alerts
    set resolved_at=now()
    where business_id=p_business_id and product_id=p_product_id and resolved_at is null;
    return;
  end if;

  if current_quantity<=minimum_quantity then
    insert into public.product_low_stock_alerts(business_id,product_id,current_quantity,minimum_quantity,suggested_quantity)
    values(p_business_id,p_product_id,current_quantity,minimum_quantity,greatest(minimum_quantity-current_quantity,0))
    on conflict (business_id,product_id) where resolved_at is null
    do update set current_quantity=excluded.current_quantity,
      minimum_quantity=excluded.minimum_quantity,
      suggested_quantity=excluded.suggested_quantity;
  else
    update public.product_low_stock_alerts
    set resolved_at=now()
    where business_id=p_business_id and product_id=p_product_id and resolved_at is null;
  end if;
end $$;
revoke all on function public.update_product_low_stock_state(uuid,uuid) from public;

create or replace function public.refresh_product_low_stock(p_business_id uuid,p_product_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  if not public.has_business_role(p_business_id,array['owner','manager','inventory']) then raise exception 'Not authorized'; end if;
  perform public.update_product_low_stock_state(p_business_id,p_product_id);
end $$;
revoke all on function public.refresh_product_low_stock(uuid,uuid) from public;
grant execute on function public.refresh_product_low_stock(uuid,uuid) to authenticated;

create or replace function public.sync_low_stock_after_movement()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform public.update_product_low_stock_state(new.business_id,new.product_id);
  return new;
end $$;
create trigger stock_movements_sync_low_stock
after insert on public.stock_movements
for each row execute function public.sync_low_stock_after_movement();

create or replace function public.sync_low_stock_after_threshold_change()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform public.update_product_low_stock_state(new.business_id,new.id);
  return new;
end $$;
create trigger products_sync_low_stock_threshold
after update of min_stock on public.products
for each row when (old.min_stock is distinct from new.min_stock)
execute function public.sync_low_stock_after_threshold_change();

create or replace function public.sync_low_stock_after_module_change()
returns trigger language plpgsql security definer set search_path='' as $$
declare product_id uuid;
        should_refresh boolean := false;
begin
  if tg_op='INSERT' then
    should_refresh:=new.module_id in ('inventory','low_stock');
  elsif tg_op='UPDATE' then
    should_refresh:=new.module_id in ('inventory','low_stock') and old.enabled is distinct from new.enabled;
  end if;
  if should_refresh then
    for product_id in select p.id from public.products p where p.business_id=new.business_id and p.archived_at is null loop
      perform public.update_product_low_stock_state(new.business_id,product_id);
    end loop;
  end if;
  return new;
end $$;
create trigger business_modules_sync_low_stock
after insert or update of enabled on public.business_modules
for each row execute function public.sync_low_stock_after_module_change();

-- Seed active alerts for existing products that are already at or below their threshold.
insert into public.product_low_stock_alerts(business_id,product_id,current_quantity,minimum_quantity,suggested_quantity)
select pi.business_id,pi.id,pi.on_hand,pi.min_stock,greatest(pi.min_stock-pi.on_hand,0)
from public.product_inventory pi
where pi.on_hand<=pi.min_stock
  and exists(select 1 from public.business_modules bm where bm.business_id=pi.business_id and bm.module_id='inventory' and bm.enabled)
  and exists(select 1 from public.business_modules bm where bm.business_id=pi.business_id and bm.module_id='low_stock' and bm.enabled)
on conflict (business_id,product_id) where resolved_at is null do nothing;

notify pgrst, 'reload schema';
