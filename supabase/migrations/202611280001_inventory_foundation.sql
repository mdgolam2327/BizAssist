create table public.product_categories (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 1 and 80),
  created_at timestamptz not null default now(),
  unique (business_id,id), unique (business_id,name)
);

create table public.warehouses (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 1 and 100),
  address text,
  created_at timestamptz not null default now(),
  unique (business_id,id), unique (business_id,name)
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  category_id uuid,
  name text not null check (char_length(trim(name)) between 1 and 160),
  sku text not null check (char_length(trim(sku)) between 1 and 80),
  barcode text,
  brand text,
  unit text not null default 'piece' check (unit in ('piece','box','kg','g','meter','liter','packet','set','bottle','serving')),
  purchase_price numeric(14,2) not null default 0 check (purchase_price >= 0),
  selling_price numeric(14,2) not null default 0 check (selling_price >= 0),
  min_stock numeric(14,3) not null default 0 check (min_stock >= 0),
  attributes jsonb not null default '{}'::jsonb check (jsonb_typeof(attributes)='object'),
  active boolean not null default true,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), archived_at timestamptz,
  unique (business_id,id),
  foreign key (business_id,category_id) references public.product_categories(business_id,id)
);
create unique index products_business_sku_unique on public.products(business_id,lower(sku)) where archived_at is null;
create unique index products_business_barcode_unique on public.products(business_id,barcode) where barcode is not null and archived_at is null;
create index products_business_created_idx on public.products(business_id,created_at desc) where archived_at is null;
create index products_business_category_idx on public.products(business_id,category_id) where archived_at is null;
create index products_attributes_idx on public.products using gin(attributes);

create table public.product_batches (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  product_id uuid not null,
  batch_number text not null check (char_length(trim(batch_number)) between 1 and 80),
  expiry_date date,
  manufacturer text,
  created_at timestamptz not null default now(),
  unique (business_id,id), unique (business_id,product_id,batch_number),
  foreign key (business_id,product_id) references public.products(business_id,id) on delete cascade
);
create index product_batches_expiry_idx on public.product_batches(business_id,expiry_date) where expiry_date is not null;

create table public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  product_id uuid not null,
  warehouse_id uuid not null,
  batch_id uuid,
  quantity_delta numeric(14,3) not null check (quantity_delta <> 0),
  unit_cost numeric(14,2) check (unit_cost is null or unit_cost >= 0),
  reason text not null check (reason in ('opening','adjustment','sale','purchase','return','damage','transfer_in','transfer_out')),
  note text,
  idempotency_key uuid,
  created_by uuid not null references auth.users(id),
  occurred_at timestamptz not null default now(),
  foreign key (business_id,product_id) references public.products(business_id,id),
  foreign key (business_id,warehouse_id) references public.warehouses(business_id,id),
  foreign key (business_id,batch_id) references public.product_batches(business_id,id),
  unique (business_id,idempotency_key)
);
create index stock_movements_product_idx on public.stock_movements(business_id,product_id,occurred_at desc);
create index stock_movements_warehouse_idx on public.stock_movements(business_id,warehouse_id,occurred_at desc);
create index stock_movements_batch_idx on public.stock_movements(business_id,batch_id) where batch_id is not null;

create or replace view public.product_inventory with (security_invoker=true) as
select p.id, p.business_id, p.category_id, coalesce(c.name,'Uncategorized') as category_name,
  p.name, p.sku, p.barcode, p.brand, p.unit, p.purchase_price, p.selling_price, p.min_stock,
  p.attributes, p.active, p.created_at, p.updated_at,
  coalesce(sum(sm.quantity_delta),0)::numeric(14,3) as on_hand,
  (select string_agg(pb.batch_number,', ' order by pb.expiry_date nulls last) from public.product_batches pb where pb.business_id=p.business_id and pb.product_id=p.id) as batch_numbers,
  (select min(pb.expiry_date) from public.product_batches pb where pb.business_id=p.business_id and pb.product_id=p.id and pb.expiry_date>=current_date) as nearest_expiry,
  case when coalesce(sum(sm.quantity_delta),0)<=0 then 'out_of_stock'
       when coalesce(sum(sm.quantity_delta),0)<=p.min_stock then 'low_stock' else 'in_stock' end as stock_status,
  lower(concat_ws(' ',p.name,p.sku,p.barcode,p.brand,p.attributes::text,
    (select string_agg(pb.batch_number,' ') from public.product_batches pb where pb.business_id=p.business_id and pb.product_id=p.id))) as search_text
from public.products p
left join public.product_categories c on c.business_id=p.business_id and c.id=p.category_id
left join public.stock_movements sm on sm.business_id=p.business_id and sm.product_id=p.id
where p.archived_at is null and p.active
group by p.id,c.name;

create or replace function public.business_inventory_summary(p_business_id uuid)
returns table(product_count bigint, total_units numeric, low_stock_count bigint, out_of_stock_count bigint, expiring_count bigint)
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.is_business_member(p_business_id) then raise exception 'Not authorized'; end if;
  return query
    select count(*)::bigint,coalesce(sum(pi.on_hand),0)::numeric,
      count(*) filter(where pi.stock_status='low_stock')::bigint,
      count(*) filter(where pi.stock_status='out_of_stock')::bigint,
      (select count(distinct active_batches.product_id)::bigint from (
        select b.id,b.product_id from public.product_batches b
        join public.stock_movements sm on sm.business_id=b.business_id and sm.batch_id=b.id
        where b.business_id=p_business_id and b.expiry_date between current_date and current_date+30
        group by b.id,b.product_id having sum(sm.quantity_delta)>0
      ) active_batches)
    from public.product_inventory pi where pi.business_id=p_business_id;
end $$;
revoke all on function public.business_inventory_summary(uuid) from public;
grant execute on function public.business_inventory_summary(uuid) to authenticated;

create or replace function public.create_business_product(
  p_business_id uuid,p_name text,p_sku text,p_barcode text,p_category text,p_brand text,p_unit text,
  p_purchase_price numeric,p_selling_price numeric,p_min_stock numeric,p_attributes jsonb,
  p_initial_stock numeric,p_batch_number text,p_expiry_date date,p_manufacturer text
) returns uuid language plpgsql security definer set search_path='' as $$
declare new_product_id uuid; category uuid; warehouse uuid; new_batch uuid; kind text;
begin
  if not public.has_business_role(p_business_id,array['owner','manager','inventory']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'Products module is disabled'; end if;
  if p_initial_stock<>0 and not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled) then raise exception 'Inventory module is disabled'; end if;
  select business_type into kind from public.businesses where id=p_business_id and archived_at is null;
  if kind is null then raise exception 'Business not found'; end if;
  if kind='pharmacy' and nullif(trim(coalesce(p_attributes->>'generic_name','')),'') is null then raise exception 'Medicine generic name is required'; end if;
  if kind='electronics' and nullif(trim(coalesce(p_attributes->>'model','')),'') is null then raise exception 'Device model is required'; end if;
  if kind='pharmacy' and p_initial_stock>0 and (nullif(trim(p_batch_number),'') is null or p_expiry_date is null) then raise exception 'Medicine batches require a batch number and expiry date'; end if;
  if p_initial_stock<0 then raise exception 'Opening stock cannot be negative'; end if;
  if p_category is not null and trim(p_category)<>'' then
    insert into public.product_categories(business_id,name) values(p_business_id,trim(p_category))
      on conflict (business_id,name) do update set name=excluded.name returning id into category;
  end if;
  insert into public.products(business_id,category_id,name,sku,barcode,brand,unit,purchase_price,selling_price,min_stock,attributes,created_by)
  values(p_business_id,category,trim(p_name),trim(p_sku),nullif(trim(p_barcode),''),nullif(trim(p_brand),''),p_unit,p_purchase_price,p_selling_price,p_min_stock,coalesce(p_attributes,'{}'::jsonb),(select auth.uid()))
  returning id into new_product_id;
  if nullif(trim(p_batch_number),'') is not null then
    insert into public.product_batches(business_id,product_id,batch_number,expiry_date,manufacturer)
    values(p_business_id,new_product_id,trim(p_batch_number),p_expiry_date,nullif(trim(p_manufacturer),'')) returning id into new_batch;
  end if;
  if p_initial_stock>0 then
    insert into public.warehouses(business_id,name) values(p_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse;
    insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,created_by)
    values(p_business_id,new_product_id,warehouse,new_batch,p_initial_stock,p_purchase_price,'opening',(select auth.uid()));
  end if;
  return new_product_id;
end $$;
revoke all on function public.create_business_product(uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb,numeric,text,date,text) from public;
grant execute on function public.create_business_product(uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb,numeric,text,date,text) to authenticated;

create or replace function public.update_business_product(
  p_business_id uuid,p_product_id uuid,p_name text,p_sku text,p_barcode text,p_category text,p_brand text,p_unit text,
  p_purchase_price numeric,p_selling_price numeric,p_min_stock numeric,p_attributes jsonb
) returns void language plpgsql security definer set search_path='' as $$
declare category uuid; kind text;
begin
  if not public.has_business_role(p_business_id,array['owner','manager','inventory']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'Products module is disabled'; end if;
  select business_type into kind from public.businesses where id=p_business_id and archived_at is null;
  if kind='pharmacy' and (nullif(trim(p_attributes->>'generic_name'),'') is null) then raise exception 'Generic name is required'; end if;
  if kind='electronics' and (nullif(trim(p_attributes->>'model'),'') is null) then raise exception 'Model is required'; end if;
  if p_category is not null and trim(p_category)<>'' then
    insert into public.product_categories(business_id,name) values(p_business_id,trim(p_category))
      on conflict (business_id,name) do update set name=excluded.name returning id into category;
  end if;
  update public.products set category_id=category,name=trim(p_name),sku=trim(p_sku),barcode=nullif(trim(p_barcode),''),brand=nullif(trim(p_brand),''),unit=p_unit,
    purchase_price=p_purchase_price,selling_price=p_selling_price,min_stock=p_min_stock,attributes=coalesce(p_attributes,'{}'::jsonb),updated_at=now()
  where business_id=p_business_id and id=p_product_id and archived_at is null;
  if not found then raise exception 'Product not found'; end if;
end $$;
revoke all on function public.update_business_product(uuid,uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb) from public;
grant execute on function public.update_business_product(uuid,uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb) to authenticated;

create or replace function public.adjust_business_stock(p_business_id uuid,p_product_id uuid,p_batch_id uuid,p_quantity_delta numeric,p_reason text,p_note text,p_idempotency_key uuid)
returns void language plpgsql security definer set search_path='' as $$
declare warehouse uuid; current_quantity numeric; kind text;
begin
  if not public.has_business_role(p_business_id,array['owner','manager','inventory']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled) then raise exception 'Inventory module is disabled'; end if;
  if p_idempotency_key is null then raise exception 'Idempotency key is required'; end if;
  if p_quantity_delta=0 or p_reason not in ('adjustment','damage','return') then raise exception 'Invalid stock adjustment'; end if;
  perform 1 from public.products where business_id=p_business_id and id=p_product_id and archived_at is null for update;
  if not found then raise exception 'Product not found'; end if;
  if exists(select 1 from public.stock_movements where business_id=p_business_id and idempotency_key=p_idempotency_key) then return; end if;
  select business_type into kind from public.businesses where id=p_business_id;
  if kind='pharmacy' and p_batch_id is null then raise exception 'Select a medicine batch'; end if;
  if p_batch_id is not null and not exists(select 1 from public.product_batches where business_id=p_business_id and product_id=p_product_id and id=p_batch_id) then raise exception 'Batch does not belong to this product'; end if;
  if p_batch_id is null then select coalesce(sum(quantity_delta),0) into current_quantity from public.stock_movements where business_id=p_business_id and product_id=p_product_id;
  else select coalesce(sum(quantity_delta),0) into current_quantity from public.stock_movements where business_id=p_business_id and product_id=p_product_id and batch_id=p_batch_id; end if;
  if current_quantity+p_quantity_delta<0 then raise exception 'Stock cannot become negative'; end if;
  insert into public.warehouses(business_id,name) values(p_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse;
  insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,reason,note,created_by,idempotency_key)
  values(p_business_id,p_product_id,warehouse,p_batch_id,p_quantity_delta,p_reason,nullif(trim(p_note),''),(select auth.uid()),p_idempotency_key)
  on conflict (business_id,idempotency_key) do nothing;
end $$;
revoke all on function public.adjust_business_stock(uuid,uuid,uuid,numeric,text,text,uuid) from public;
grant execute on function public.adjust_business_stock(uuid,uuid,uuid,numeric,text,text,uuid) to authenticated;

create or replace function public.touch_updated_at() returns trigger language plpgsql set search_path='' as $$ begin new.updated_at=now(); return new; end $$;
create trigger products_touch_updated_at before update on public.products for each row execute function public.touch_updated_at();

alter table public.product_categories enable row level security;
alter table public.warehouses enable row level security;
alter table public.products enable row level security;
alter table public.product_batches enable row level security;
alter table public.stock_movements enable row level security;

create policy "members read product categories" on public.product_categories for select to authenticated using(public.is_business_member(business_id));
create policy "members read warehouses" on public.warehouses for select to authenticated using(public.is_business_member(business_id));
create policy "members read products" on public.products for select to authenticated using(public.is_business_member(business_id));
create policy "members read product batches" on public.product_batches for select to authenticated using(public.is_business_member(business_id));
create policy "members read stock movements" on public.stock_movements for select to authenticated using(public.is_business_member(business_id));

grant select on public.product_categories,public.warehouses,public.products,public.product_batches,public.stock_movements to authenticated;
grant select on public.product_inventory to authenticated;

comment on table public.stock_movements is 'Append-only inventory ledger. Do not update or delete movements; add a correcting movement instead.';
notify pgrst, 'reload schema';
