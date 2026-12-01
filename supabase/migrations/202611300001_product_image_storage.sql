alter table public.products
  add column image_path text,
  add constraint products_image_path_format check (
    image_path is null or image_path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$'
  );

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
    (select string_agg(pb.batch_number,' ') from public.product_batches pb where pb.business_id=p.business_id and pb.product_id=p.id))) as search_text,
  p.image_path
from public.products p
left join public.product_categories c on c.business_id=p.business_id and c.id=p.category_id
left join public.stock_movements sm on sm.business_id=p.business_id and sm.product_id=p.id
where p.archived_at is null and p.active
group by p.id,c.name;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('bizassist-product-images','bizassist-product-images',false,5242880,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set
  name=excluded.name,
  public=false,
  file_size_limit=excluded.file_size_limit,
  allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists "business members view product images" on storage.objects;
create policy "business members view product images" on storage.objects
for select to authenticated
using (
  bucket_id='bizassist-product-images'
  and exists (
    select 1 from public.products p
    where p.business_id::text=(storage.foldername(name))[1]
      and p.id::text=(storage.foldername(name))[2]
      and p.image_path=name
      and public.is_business_member(p.business_id)
  )
);

drop policy if exists "authorized users upload product images" on storage.objects;
create policy "authorized users upload product images" on storage.objects
for insert to authenticated
with check (
  bucket_id='bizassist-product-images'
  and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$'
  and exists (
    select 1 from public.businesses b
    where b.id::text=(storage.foldername(name))[1]
      and public.has_business_role(b.id,array['owner','manager','inventory'])
      and exists(select 1 from public.business_modules bm where bm.business_id=b.id and bm.module_id='products' and bm.enabled)
  )
);

drop policy if exists "authorized users delete product images" on storage.objects;
create policy "authorized users delete product images" on storage.objects
for delete to authenticated
using (
  bucket_id='bizassist-product-images'
  and exists (
    select 1 from public.businesses b
    where b.id::text=(storage.foldername(name))[1]
      and public.has_business_role(b.id,array['owner','manager','inventory'])
  )
);

create or replace function public.create_business_product_with_image(
  p_product_id uuid,p_business_id uuid,p_name text,p_sku text,p_barcode text,p_category text,p_brand text,p_unit text,
  p_purchase_price numeric,p_selling_price numeric,p_min_stock numeric,p_attributes jsonb,
  p_initial_stock numeric,p_batch_number text,p_expiry_date date,p_manufacturer text,p_image_path text
) returns uuid language plpgsql security definer set search_path='' as $$
declare category uuid; warehouse uuid; new_batch uuid; kind text;
begin
  if not public.has_business_role(p_business_id,array['owner','manager','inventory']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'Products module is disabled'; end if;
  if p_initial_stock<>0 and not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled) then raise exception 'Inventory module is disabled'; end if;
  select business_type into kind from public.businesses where id=p_business_id and archived_at is null;
  if kind is null then raise exception 'Business not found'; end if;
  if p_image_path !~ ('^'||p_business_id::text||'/'||p_product_id::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$') then raise exception 'Invalid product image path'; end if;
  if not exists(select 1 from storage.objects where bucket_id='bizassist-product-images' and name=p_image_path) then raise exception 'Product image upload was not found'; end if;
  if kind='pharmacy' and nullif(trim(coalesce(p_attributes->>'generic_name','')),'') is null then raise exception 'Medicine generic name is required'; end if;
  if kind='electronics' and nullif(trim(coalesce(p_attributes->>'model','')),'') is null then raise exception 'Device model is required'; end if;
  if kind='pharmacy' and p_initial_stock>0 and (nullif(trim(p_batch_number),'') is null or p_expiry_date is null) then raise exception 'Medicine batches require a batch number and expiry date'; end if;
  if p_initial_stock<0 then raise exception 'Opening stock cannot be negative'; end if;
  if p_category is not null and trim(p_category)<>'' then
    insert into public.product_categories(business_id,name) values(p_business_id,trim(p_category))
      on conflict (business_id,name) do update set name=excluded.name returning id into category;
  end if;
  insert into public.products(id,business_id,category_id,name,sku,barcode,brand,unit,purchase_price,selling_price,min_stock,attributes,image_path,created_by)
  values(p_product_id,p_business_id,category,trim(p_name),trim(p_sku),nullif(trim(p_barcode),''),nullif(trim(p_brand),''),p_unit,p_purchase_price,p_selling_price,p_min_stock,coalesce(p_attributes,'{}'::jsonb),p_image_path,(select auth.uid()));
  if nullif(trim(p_batch_number),'') is not null then
    insert into public.product_batches(business_id,product_id,batch_number,expiry_date,manufacturer)
    values(p_business_id,p_product_id,trim(p_batch_number),p_expiry_date,nullif(trim(p_manufacturer),'')) returning id into new_batch;
  end if;
  if p_initial_stock>0 then
    insert into public.warehouses(business_id,name) values(p_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse;
    insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,created_by)
    values(p_business_id,p_product_id,warehouse,new_batch,p_initial_stock,p_purchase_price,'opening',(select auth.uid()));
  end if;
  return p_product_id;
end $$;
revoke all on function public.create_business_product_with_image(uuid,uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb,numeric,text,date,text,text) from public;
grant execute on function public.create_business_product_with_image(uuid,uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb,numeric,text,date,text,text) to authenticated;

create or replace function public.update_business_product_with_image(
  p_business_id uuid,p_product_id uuid,p_name text,p_sku text,p_barcode text,p_category text,p_brand text,p_unit text,
  p_purchase_price numeric,p_selling_price numeric,p_min_stock numeric,p_attributes jsonb,p_image_path text
) returns text language plpgsql security definer set search_path='' as $$
declare category uuid; kind text; previous_path text;
begin
  if not public.has_business_role(p_business_id,array['owner','manager','inventory']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'Products module is disabled'; end if;
  select business_type into kind from public.businesses where id=p_business_id and archived_at is null;
  if kind is null then raise exception 'Business not found'; end if;
  if p_image_path is not null then
    if p_image_path !~ ('^'||p_business_id::text||'/'||p_product_id::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$') then raise exception 'Invalid product image path'; end if;
    if not exists(select 1 from storage.objects where bucket_id='bizassist-product-images' and name=p_image_path) then raise exception 'Product image upload was not found'; end if;
  end if;
  if kind='pharmacy' and nullif(trim(coalesce(p_attributes->>'generic_name','')),'') is null then raise exception 'Generic name is required'; end if;
  if kind='electronics' and nullif(trim(coalesce(p_attributes->>'model','')),'') is null then raise exception 'Device model is required'; end if;
  if p_category is not null and trim(p_category)<>'' then
    insert into public.product_categories(business_id,name) values(p_business_id,trim(p_category))
      on conflict (business_id,name) do update set name=excluded.name returning id into category;
  end if;
  select image_path into previous_path from public.products where business_id=p_business_id and id=p_product_id and archived_at is null for update;
  if not found then raise exception 'Product not found'; end if;
  update public.products set category_id=category,name=trim(p_name),sku=trim(p_sku),barcode=nullif(trim(p_barcode),''),brand=nullif(trim(p_brand),''),unit=p_unit,
    purchase_price=p_purchase_price,selling_price=p_selling_price,min_stock=p_min_stock,attributes=coalesce(p_attributes,'{}'::jsonb),image_path=p_image_path,updated_at=now()
  where business_id=p_business_id and id=p_product_id and archived_at is null;
  return previous_path;
end $$;
revoke all on function public.update_business_product_with_image(uuid,uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb,text) from public;
grant execute on function public.update_business_product_with_image(uuid,uuid,text,text,text,text,text,text,numeric,numeric,numeric,jsonb,text) to authenticated;

notify pgrst, 'reload schema';
