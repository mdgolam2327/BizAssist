-- Business-to-business inventory transfers. Invoice numbers and stock ledger changes
-- are generated atomically by the RPC functions below.
create sequence public.wholesale_invoice_number_seq as bigint;

-- Required for the composite keys that prove a transferred batch belongs to its product.
create unique index product_batches_business_product_id_unique
  on public.product_batches(business_id,product_id,id);

insert into public.industry_modules(id,name,description,category)
values('wholesale_transfers','Wholesale transfers','Business-to-business invoices and stock transfers.','optional')
on conflict(id) do update set name=excluded.name,description=excluded.description,category=excluded.category;

insert into public.industry_module_types(business_type_id,module_id)
select id,'wholesale_transfers' from public.business_types where active
on conflict do nothing;

insert into public.business_modules(business_id,module_id,enabled,enabled_by)
select b.id,'wholesale_transfers',true,b.created_by from public.businesses b
on conflict(business_id,module_id) do nothing;

create table public.wholesale_transfers (
  id uuid primary key default gen_random_uuid(),
  invoice_number text not null unique,
  request_key uuid not null,
  seller_business_id uuid not null references public.businesses(id),
  buyer_business_id uuid not null references public.businesses(id),
  seller_name text not null,
  seller_owner_name text not null,
  seller_phone text not null,
  seller_address text,
  seller_gstin text,
  buyer_name text not null,
  buyer_owner_name text not null,
  buyer_phone text not null,
  buyer_address text,
  buyer_gstin text,
  currency char(3) not null,
  created_by uuid not null references auth.users(id),
  status text not null default 'pending' check(status in ('pending','partially_accepted','accepted','partially_rejected','rejected','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  cancelled_at timestamptz,
  check(seller_business_id<>buyer_business_id),
  unique(seller_business_id,request_key)
);
create index wholesale_transfers_seller_created_idx on public.wholesale_transfers(seller_business_id,created_at desc);
create index wholesale_transfers_buyer_created_idx on public.wholesale_transfers(buyer_business_id,created_at desc);

create table public.wholesale_transfer_items (
  id uuid primary key default gen_random_uuid(),
  transfer_id uuid not null,
  seller_business_id uuid not null,
  buyer_business_id uuid not null,
  seller_product_id uuid not null,
  seller_batch_id uuid,
  buyer_product_id uuid,
  buyer_batch_id uuid,
  product_name text not null,
  product_sku text not null,
  product_barcode text,
  batch_number text,
  expiry_date date,
  manufacturer text,
  image_path text,
  unit text not null,
  quantity numeric(14,3) not null check(quantity>0),
  accepted_quantity numeric(14,3) not null default 0 check(accepted_quantity>=0),
  rejected_quantity numeric(14,3) not null default 0 check(rejected_quantity>=0),
  unit_price numeric(14,2) not null check(unit_price>=0),
  rejection_reason text,
  processed_at timestamptz,
  created_at timestamptz not null default now(),
  foreign key(transfer_id) references public.wholesale_transfers(id) on delete restrict,
  foreign key(seller_business_id,seller_product_id) references public.products(business_id,id),
  foreign key(seller_business_id,seller_product_id,seller_batch_id) references public.product_batches(business_id,product_id,id),
  foreign key(buyer_business_id,buyer_product_id) references public.products(business_id,id),
  foreign key(buyer_business_id,buyer_product_id,buyer_batch_id) references public.product_batches(business_id,product_id,id),
  check(accepted_quantity+rejected_quantity<=quantity)
);
create index wholesale_transfer_items_transfer_idx on public.wholesale_transfer_items(transfer_id);

create table public.wholesale_transfer_events (
  id uuid primary key default gen_random_uuid(),
  transfer_id uuid not null references public.wholesale_transfers(id),
  item_id uuid not null references public.wholesale_transfer_items(id),
  buyer_business_id uuid not null,
  request_key uuid not null,
  accepted_delta numeric(14,3) not null default 0 check(accepted_delta>=0),
  rejected_delta numeric(14,3) not null default 0 check(rejected_delta>=0),
  buyer_product_id uuid,
  rejection_reason text,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  check(accepted_delta+rejected_delta>0),
  foreign key(buyer_business_id,buyer_product_id) references public.products(business_id,id)
);
create unique index wholesale_transfer_event_request_item_unique on public.wholesale_transfer_events(transfer_id,request_key,item_id);
create index wholesale_transfer_events_transfer_idx on public.wholesale_transfer_events(transfer_id,created_at);

create table public.business_notifications (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  transfer_id uuid not null references public.wholesale_transfers(id),
  notification_type text not null check(notification_type in ('wholesale_item_processed','wholesale_transfer_completed','wholesale_transfer_cancelled')),
  title text not null,
  body text not null,
  details jsonb not null default '{}'::jsonb check(jsonb_typeof(details)='object'),
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index business_notifications_business_created_idx on public.business_notifications(business_id,created_at desc);

create table public.wholesale_business_links (
  id uuid primary key default gen_random_uuid(),
  seller_business_id uuid not null references public.businesses(id),
  buyer_business_id uuid not null references public.businesses(id),
  seller_name text not null,
  buyer_name text not null,
  requested_by uuid not null references auth.users(id),
  status text not null default 'pending' check(status in ('pending','accepted','rejected')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  check(seller_business_id<>buyer_business_id),
  unique(seller_business_id,buyer_business_id)
);
create index wholesale_business_links_buyer_status_idx on public.wholesale_business_links(buyer_business_id,status);

alter table public.wholesale_transfers enable row level security;
alter table public.wholesale_transfer_items enable row level security;
alter table public.wholesale_transfer_events enable row level security;
alter table public.business_notifications enable row level security;
alter table public.wholesale_business_links enable row level security;

create policy "transfer parties read wholesale transfers" on public.wholesale_transfers
for select to authenticated using(public.is_business_member(seller_business_id) or public.is_business_member(buyer_business_id));
create policy "transfer parties read transfer items" on public.wholesale_transfer_items
for select to authenticated using(exists(select 1 from public.wholesale_transfers t where t.id=transfer_id and (public.is_business_member(t.seller_business_id) or public.is_business_member(t.buyer_business_id))));
create policy "transfer parties read transfer events" on public.wholesale_transfer_events
for select to authenticated using(exists(select 1 from public.wholesale_transfers t where t.id=transfer_id and (public.is_business_member(t.seller_business_id) or public.is_business_member(t.buyer_business_id))));
create policy "business members read notifications" on public.business_notifications
for select to authenticated using(public.is_business_member(business_id));
create policy "business members mark notifications read" on public.business_notifications
for update to authenticated using(public.is_business_member(business_id)) with check(public.is_business_member(business_id));
create policy "wholesale partner parties read link requests" on public.wholesale_business_links
for select to authenticated using(public.is_business_member(seller_business_id) or public.is_business_member(buyer_business_id));
grant select on public.wholesale_transfers,public.wholesale_transfer_items,public.wholesale_transfer_events,public.business_notifications to authenticated;
grant update(read_at) on public.business_notifications to authenticated;
grant select on public.wholesale_business_links to authenticated;

create or replace function public.get_wholesale_sellable_inventory(p_business_id uuid)
returns table(product_id uuid,name text,sku text,barcode text,unit text,selling_price numeric,on_hand numeric,batch_id uuid,batch_number text,expiry_date date,manufacturer text)
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.has_business_role(p_business_id,array['owner','manager','sales','inventory']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='wholesale_transfers' and enabled) then raise exception 'Wholesale inventory is disabled'; end if;
  return query
  with batched as (
    select pb.business_id,pb.product_id,pb.id,pb.batch_number,pb.expiry_date,pb.manufacturer,sum(sm.quantity_delta)::numeric(14,3) quantity
    from public.product_batches pb join public.stock_movements sm on sm.business_id=pb.business_id and sm.product_id=pb.product_id and sm.batch_id=pb.id
    where pb.business_id=p_business_id group by pb.business_id,pb.product_id,pb.id,pb.batch_number,pb.expiry_date,pb.manufacturer having sum(sm.quantity_delta)>0
  ), unbatched as (
    select sm.business_id,sm.product_id,sum(sm.quantity_delta)::numeric(14,3) quantity
    from public.stock_movements sm where sm.business_id=p_business_id and sm.batch_id is null group by sm.business_id,sm.product_id having sum(sm.quantity_delta)>0
  )
  select p.id,p.name,p.sku,p.barcode,p.unit,p.selling_price,b.quantity,b.id,b.batch_number,b.expiry_date,b.manufacturer
  from batched b join public.products p on p.business_id=b.business_id and p.id=b.product_id where p.active and p.archived_at is null
  union all
  select p.id,p.name,p.sku,p.barcode,p.unit,p.selling_price,u.quantity,null::uuid,null::text,null::date,null::text
  from unbatched u join public.products p on p.business_id=u.business_id and p.id=u.product_id where p.active and p.archived_at is null
  order by 2,9 nulls first;
end $$;
revoke all on function public.get_wholesale_sellable_inventory(uuid) from public;
grant execute on function public.get_wholesale_sellable_inventory(uuid) to authenticated;

create or replace function public.request_wholesale_business_link(p_seller_business_id uuid,p_buyer_business_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare seller public.businesses; buyer public.businesses; link_id uuid;
begin
  if not public.has_business_role(p_seller_business_id,array['owner','manager']) then raise exception 'Not authorized'; end if;
  if p_seller_business_id=p_buyer_business_id then raise exception 'Choose another business'; end if;
  select * into seller from public.businesses where id=p_seller_business_id and archived_at is null;
  select * into buyer from public.businesses where id=p_buyer_business_id and archived_at is null;
  if seller.id is null or buyer.id is null then raise exception 'Business not available'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_seller_business_id and module_id='wholesale_transfers' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_buyer_business_id and module_id='wholesale_transfers' and enabled) then raise exception 'Wholesale transfers are disabled'; end if;
  insert into public.wholesale_business_links(seller_business_id,buyer_business_id,seller_name,buyer_name,requested_by)
  values(p_seller_business_id,p_buyer_business_id,seller.name,buyer.name,(select auth.uid()))
  on conflict(seller_business_id,buyer_business_id) do update set seller_name=excluded.seller_name,buyer_name=excluded.buyer_name,
    requested_by=excluded.requested_by,status=case when public.wholesale_business_links.status='accepted' then 'accepted' else 'pending' end,
    created_at=case when public.wholesale_business_links.status='accepted' then public.wholesale_business_links.created_at else now() end,
    responded_at=case when public.wholesale_business_links.status='accepted' then public.wholesale_business_links.responded_at else null end
  returning id into link_id;
  return link_id;
end $$;
revoke all on function public.request_wholesale_business_link(uuid,uuid) from public;
grant execute on function public.request_wholesale_business_link(uuid,uuid) to authenticated;

create or replace function public.respond_wholesale_business_link(p_link_id uuid,p_accept boolean)
returns void language plpgsql security definer set search_path='' as $$
declare link public.wholesale_business_links;
begin
  select * into link from public.wholesale_business_links where id=p_link_id for update;
  if not found then raise exception 'Request not found'; end if;
  if not public.has_business_role(link.buyer_business_id,array['owner','manager']) then raise exception 'Only the buyer business owner or manager can respond'; end if;
  if not exists(select 1 from public.business_modules where business_id=link.buyer_business_id and module_id='wholesale_transfers' and enabled) then raise exception 'Wholesale transfers are disabled'; end if;
  if link.status<>'pending' then raise exception 'This request has already been answered'; end if;
  update public.wholesale_business_links set status=case when p_accept then 'accepted' else 'rejected' end,responded_at=now() where id=link.id;
end $$;
revoke all on function public.respond_wholesale_business_link(uuid,boolean) from public;
grant execute on function public.respond_wholesale_business_link(uuid,boolean) to authenticated;

create or replace function public.create_wholesale_transfer(p_seller_business_id uuid,p_buyer_business_id uuid,p_request_key uuid,p_items jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare transfer_id uuid; seller_product record; source_batch public.product_batches; item_json jsonb; item_id uuid; warehouse_id uuid; on_hand numeric; requested numeric; next_invoice bigint; line_count integer:=0; invoice text; seller_biz public.businesses; buyer_biz public.businesses; source_batch_id uuid;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
  if not public.has_business_role(p_seller_business_id,array['owner','manager','sales','inventory']) then raise exception 'Not authorized as seller'; end if;
  if not public.is_business_member(p_buyer_business_id) and not exists(select 1 from public.wholesale_business_links l where l.seller_business_id=p_seller_business_id and l.buyer_business_id=p_buyer_business_id and l.status='accepted') then raise exception 'Buyer business is not an approved wholesale partner'; end if;
  if p_seller_business_id=p_buyer_business_id then raise exception 'Choose a different buyer business'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_seller_business_id and module_id='wholesale_transfers' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_buyer_business_id and module_id='wholesale_transfers' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_seller_business_id and module_id='inventory' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_buyer_business_id and module_id='inventory' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_seller_business_id and module_id='products' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_buyer_business_id and module_id='products' and enabled) then raise exception 'Products, inventory, and wholesale transfers must be enabled for both businesses'; end if;
  if p_request_key is null then raise exception 'Invalid transfer request key'; end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'Transfer items must be an array'; end if;
  if jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>100 then raise exception 'Invalid transfer item count'; end if;
  select id into transfer_id from public.wholesale_transfers where seller_business_id=p_seller_business_id and request_key=p_request_key;
  if transfer_id is not null then return transfer_id; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_seller_business_id::text||p_request_key::text,0));
  select id into transfer_id from public.wholesale_transfers where seller_business_id=p_seller_business_id and request_key=p_request_key;
  if transfer_id is not null then return transfer_id; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as x(value) group by (value->>'product_id')::uuid,coalesce(nullif(value->>'seller_batch_id','')::uuid,'00000000-0000-0000-0000-000000000000'::uuid) having count(*)>1) then raise exception 'Each product batch may appear once per invoice'; end if;
  next_invoice:=nextval('public.wholesale_invoice_number_seq');
  invoice:='BA-'||to_char(now(),'YYYY')||'-'||lpad(next_invoice::text,9,'0');
  select * into seller_biz from public.businesses where id=p_seller_business_id;
  select * into buyer_biz from public.businesses where id=p_buyer_business_id;
  insert into public.wholesale_transfers(invoice_number,request_key,seller_business_id,buyer_business_id,seller_name,seller_owner_name,seller_phone,seller_address,seller_gstin,buyer_name,buyer_owner_name,buyer_phone,buyer_address,buyer_gstin,currency,created_by)
  values(invoice,p_request_key,p_seller_business_id,p_buyer_business_id,seller_biz.name,seller_biz.owner_name,seller_biz.phone,seller_biz.address,seller_biz.gstin,buyer_biz.name,buyer_biz.owner_name,buyer_biz.phone,buyer_biz.address,buyer_biz.gstin,seller_biz.currency,(select auth.uid())) returning id into transfer_id;
  insert into public.warehouses(business_id,name) values(p_seller_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse_id;
  for item_json in select value from jsonb_array_elements(p_items) order by value->>'product_id' loop
    source_batch:=null;
    if length(coalesce(item_json->>'product_id',''))<>36 then raise exception 'Invalid product'; end if;
    requested:=(item_json->>'quantity')::numeric;
    if requested<=0 or requested>99999999999.999 or requested<>round(requested,3) then raise exception 'Quantity must be greater than zero and use no more than three decimal places'; end if;
    if (item_json->>'unit_price') is null or (item_json->>'unit_price')::numeric<0 or (item_json->>'unit_price')::numeric>999999999999.99 or (item_json->>'unit_price')::numeric<>round((item_json->>'unit_price')::numeric,2) then raise exception 'Invalid unit price'; end if;
    select p.id,p.name,p.sku,p.barcode,p.unit,p.image_path,p.min_stock into seller_product
      from public.products p where p.business_id=p_seller_business_id and p.id=(item_json->>'product_id')::uuid and p.active and p.archived_at is null for update;
    if not found then raise exception 'A product is unavailable'; end if;
    source_batch_id:=nullif(item_json->>'seller_batch_id','')::uuid;
    if seller_biz.business_type='pharmacy' and source_batch_id is null then raise exception 'Medicine transfers require a source batch'; end if;
    if source_batch_id is not null then
      select * into source_batch from public.product_batches pb where pb.business_id=p_seller_business_id and pb.product_id=seller_product.id and pb.id=source_batch_id;
      if not found then raise exception 'A stock batch does not belong to this product'; end if;
      select coalesce(sum(sm.quantity_delta),0) into on_hand from public.stock_movements sm where sm.business_id=p_seller_business_id and sm.product_id=seller_product.id and sm.batch_id=source_batch_id;
    else
      select coalesce(sum(sm.quantity_delta),0) into on_hand from public.stock_movements sm where sm.business_id=p_seller_business_id and sm.product_id=seller_product.id and sm.batch_id is null;
    end if;
    if on_hand<requested then raise exception 'Insufficient stock for %',seller_product.name; end if;
    insert into public.wholesale_transfer_items(transfer_id,seller_business_id,buyer_business_id,seller_product_id,seller_batch_id,product_name,product_sku,product_barcode,batch_number,expiry_date,manufacturer,image_path,unit,quantity,unit_price)
      values(transfer_id,p_seller_business_id,p_buyer_business_id,seller_product.id,source_batch_id,seller_product.name,seller_product.sku,seller_product.barcode,source_batch.batch_number,source_batch.expiry_date,source_batch.manufacturer,seller_product.image_path,seller_product.unit,requested,(item_json->>'unit_price')::numeric)
      returning id into item_id;
    insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key)
      values(p_seller_business_id,seller_product.id,warehouse_id,source_batch_id,-requested,(item_json->>'unit_price')::numeric,'transfer_out','Wholesale invoice '||invoice,(select auth.uid()),item_id);
    line_count:=line_count+1;
  end loop;
  if line_count=0 then raise exception 'Add at least one product'; end if;
  return transfer_id;
end $$;
revoke all on function public.create_wholesale_transfer(uuid,uuid,uuid,jsonb) from public;
grant execute on function public.create_wholesale_transfer(uuid,uuid,uuid,jsonb) to authenticated;

create or replace function public.process_wholesale_transfer_items(p_transfer_id uuid,p_request_key uuid,p_items jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare t public.wholesale_transfers; x jsonb; item public.wholesale_transfer_items; accept_qty numeric; reject_qty numeric; remaining numeric; buyer_product uuid; buyer_batch uuid; buyer_warehouse uuid; seller_warehouse uuid; buyer_name text; seller_name text; event_id uuid; new_status text; notifications jsonb:='[]'::jsonb; notification_body text; all_processed boolean;
begin
  select * into t from public.wholesale_transfers where id=p_transfer_id for update;
  if not found then raise exception 'Invoice not found'; end if;
  if not public.has_business_role(t.buyer_business_id,array['owner','manager','inventory']) then raise exception 'Only the buyer can process this invoice'; end if;
  if not exists(select 1 from public.business_modules where business_id=t.buyer_business_id and module_id='wholesale_transfers' and enabled)
    or not exists(select 1 from public.business_modules where business_id=t.buyer_business_id and module_id='inventory' and enabled)
    or not exists(select 1 from public.business_modules where business_id=t.buyer_business_id and module_id='products' and enabled) then raise exception 'Buyer wholesale inventory is disabled'; end if;
  if t.status='cancelled' then raise exception 'This invoice has been cancelled'; end if;
  if p_request_key is null then raise exception 'Processing request key is required'; end if;
  if exists(select 1 from public.wholesale_transfer_events e where e.transfer_id=t.id and e.request_key=p_request_key) then
    return jsonb_build_object('status',t.status,'invoice_number',t.invoice_number,'replayed',true);
  end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'Invoice items must be an array'; end if;
  if jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>100 then raise exception 'Select between one and 100 items'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as x(value) group by (value->>'item_id')::uuid having count(*)>1) then raise exception 'An invoice item may only be processed once per request'; end if;
  select name into buyer_name from public.businesses where id=t.buyer_business_id;
  select name into seller_name from public.businesses where id=t.seller_business_id;
  insert into public.warehouses(business_id,name) values(t.buyer_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into buyer_warehouse;
  insert into public.warehouses(business_id,name) values(t.seller_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into seller_warehouse;
  for x in select value from jsonb_array_elements(p_items) loop
    select * into item from public.wholesale_transfer_items i where i.id=(x->>'item_id')::uuid and i.transfer_id=t.id for update;
    if not found then raise exception 'An invoice item was not found'; end if;
    accept_qty:=coalesce((x->>'accepted_quantity')::numeric,0);reject_qty:=coalesce((x->>'rejected_quantity')::numeric,0);
    if accept_qty<0 or reject_qty<0 or accept_qty+reject_qty<=0 or accept_qty<>round(accept_qty,3) or reject_qty<>round(reject_qty,3) then raise exception 'Enter a valid processing quantity'; end if;
    remaining:=item.quantity-item.accepted_quantity-item.rejected_quantity;
    if accept_qty+reject_qty>remaining then raise exception 'Processing quantity exceeds the remaining quantity'; end if;
    buyer_product:=nullif(x->>'buyer_product_id','')::uuid;
    buyer_batch:=item.buyer_batch_id;
    if accept_qty>0 then
      if buyer_product is null or not exists(select 1 from public.products p where p.id=buyer_product and p.business_id=t.buyer_business_id and p.active and p.archived_at is null and p.unit=item.unit) then raise exception 'Choose a buyer inventory product with a matching unit'; end if;
      if item.buyer_product_id is not null and item.buyer_product_id<>buyer_product then raise exception 'Use the same buyer product for each partial acceptance'; end if;
      if item.seller_batch_id is not null then
        if buyer_batch is null then
          insert into public.product_batches(business_id,product_id,batch_number,expiry_date,manufacturer)
          values(t.buyer_business_id,buyer_product,item.batch_number,item.expiry_date,item.manufacturer)
          on conflict(business_id,product_id,batch_number) do update set batch_number=excluded.batch_number
          returning id into buyer_batch;
          if exists(select 1 from public.product_batches pb where pb.id=buyer_batch and (pb.expiry_date is distinct from item.expiry_date or pb.manufacturer is distinct from item.manufacturer)) then raise exception 'The buyer product already has this batch number with different details'; end if;
        end if;
      elsif exists(select 1 from public.products p where p.business_id=t.buyer_business_id and p.id=buyer_product and (select b.business_type from public.businesses b where b.id=t.buyer_business_id)='pharmacy') then
        raise exception 'Medicine transfers require a source batch';
      end if;
    end if;
    if reject_qty>0 and length(trim(coalesce(x->>'rejection_reason','')))<2 then raise exception 'Enter a reason for rejected quantity'; end if;
    event_id:=gen_random_uuid();
    insert into public.wholesale_transfer_events(id,transfer_id,item_id,buyer_business_id,request_key,accepted_delta,rejected_delta,buyer_product_id,rejection_reason,created_by)
    values(event_id,t.id,item.id,t.buyer_business_id,p_request_key,accept_qty,reject_qty,buyer_product,case when reject_qty>0 then left(trim(x->>'rejection_reason'),500) end,(select auth.uid()));
    if accept_qty>0 then
      insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key)
      values(t.buyer_business_id,buyer_product,buyer_warehouse,buyer_batch,accept_qty,item.unit_price,'transfer_in','Wholesale invoice '||t.invoice_number,(select auth.uid()),event_id);
    end if;
    if reject_qty>0 then
      insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key)
      values(t.seller_business_id,item.seller_product_id,seller_warehouse,item.seller_batch_id,reject_qty,item.unit_price,'return','Rejected from wholesale invoice '||t.invoice_number,(select auth.uid()),event_id);
    end if;
    update public.wholesale_transfer_items i set accepted_quantity=i.accepted_quantity+accept_qty,rejected_quantity=i.rejected_quantity+reject_qty,buyer_product_id=coalesce(buyer_product,i.buyer_product_id),buyer_batch_id=coalesce(buyer_batch,i.buyer_batch_id),rejection_reason=case when reject_qty>0 then left(trim(x->>'rejection_reason'),500) else i.rejection_reason end,processed_at=now() where i.id=item.id;
    notifications:=notifications||jsonb_build_array(jsonb_build_object('product',item.product_name,'accepted',accept_qty,'rejected',reject_qty,'reason',case when reject_qty>0 then left(trim(x->>'rejection_reason'),500) else null end));
  end loop;
  select string_agg(concat(v->>'product',' accepted ',coalesce(v->>'accepted','0'),', rejected ',coalesce(v->>'rejected','0'),case when nullif(v->>'reason','') is not null then ' ('||v->>'reason'||')' else '' end),'; ')
  into notification_body from jsonb_array_elements(notifications) as n(v);
  select bool_and(i.accepted_quantity+i.rejected_quantity>=i.quantity) into all_processed from public.wholesale_transfer_items i where i.transfer_id=t.id;
  if all_processed then
    select case when sum(i.accepted_quantity)=0 then 'rejected' when sum(i.rejected_quantity)=0 then 'accepted' else 'partially_rejected' end into new_status from public.wholesale_transfer_items i where i.transfer_id=t.id;
  elsif exists(select 1 from public.wholesale_transfer_items i where i.transfer_id=t.id and i.rejected_quantity>0) then new_status:='partially_rejected';
  elsif exists(select 1 from public.wholesale_transfer_items i where i.transfer_id=t.id and i.accepted_quantity>0) then new_status:='partially_accepted';
  else new_status:='pending'; end if;
  update public.wholesale_transfers set status=new_status,updated_at=now() where id=t.id;
  insert into public.business_notifications(business_id,transfer_id,notification_type,title,body,details)
  values(t.seller_business_id,t.id,'wholesale_item_processed','Wholesale invoice updated',buyer_name||' processed invoice '||t.invoice_number||': '||coalesce(notification_body,''),jsonb_build_object('invoice_number',t.invoice_number,'buyer_business',buyer_name,'items',notifications,'processed_at',now()));
  if all_processed then
    insert into public.business_notifications(business_id,transfer_id,notification_type,title,body,details)
    values(t.seller_business_id,t.id,'wholesale_transfer_completed','Wholesale invoice completed','All products on invoice '||t.invoice_number||' have been processed by '||buyer_name,jsonb_build_object('invoice_number',t.invoice_number,'buyer_business',buyer_name,'status',new_status,'processed_at',now()));
  end if;
  return jsonb_build_object('status',new_status,'invoice_number',t.invoice_number,'seller_business',seller_name,'processed',notifications);
end $$;
revoke all on function public.process_wholesale_transfer_items(uuid,uuid,jsonb) from public;
grant execute on function public.process_wholesale_transfer_items(uuid,uuid,jsonb) to authenticated;

create or replace function public.cancel_wholesale_transfer(p_transfer_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare t public.wholesale_transfers; seller_warehouse uuid; i record;
begin
  select * into t from public.wholesale_transfers where id=p_transfer_id for update;
  if not found then raise exception 'Invoice not found'; end if;
  if not public.has_business_role(t.seller_business_id,array['owner','manager']) then raise exception 'Only the seller can cancel this invoice'; end if;
  if not exists(select 1 from public.business_modules where business_id=t.seller_business_id and module_id='wholesale_transfers' and enabled)
    or not exists(select 1 from public.business_modules where business_id=t.seller_business_id and module_id='inventory' and enabled) then raise exception 'Seller inventory is disabled'; end if;
  if t.status<>'pending' then raise exception 'Only an unprocessed pending invoice can be cancelled'; end if;
  insert into public.warehouses(business_id,name) values(t.seller_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into seller_warehouse;
  for i in select * from public.wholesale_transfer_items where transfer_id=t.id order by id for update loop
    insert into public.stock_movements(business_id,product_id,warehouse_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key)
    values(t.seller_business_id,i.seller_product_id,seller_warehouse,i.seller_batch_id,i.quantity,i.unit_price,'return','Cancelled wholesale invoice '||t.invoice_number,(select auth.uid()),gen_random_uuid());
  end loop;
  update public.wholesale_transfers set status='cancelled',cancelled_at=now(),updated_at=now() where id=t.id;
  insert into public.business_notifications(business_id,transfer_id,notification_type,title,body,details)
  values(t.buyer_business_id,t.id,'wholesale_transfer_cancelled','Incoming wholesale invoice cancelled','Invoice '||t.invoice_number||' was cancelled by the seller.',jsonb_build_object('invoice_number',t.invoice_number,'seller_business',t.seller_business_id,'cancelled_at',now()));
end $$;
revoke all on function public.cancel_wholesale_transfer(uuid) from public;
grant execute on function public.cancel_wholesale_transfer(uuid) to authenticated;

notify pgrst,'reload schema';
