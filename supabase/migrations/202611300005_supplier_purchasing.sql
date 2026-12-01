-- Supplier accounts, purchase orders, receipts, supplier invoices, payments and returns.
create sequence public.purchase_order_number_seq as bigint;
create sequence public.purchase_invoice_number_seq as bigint;
create sequence public.goods_receipt_number_seq as bigint;
create sequence public.purchase_return_number_seq as bigint;

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null check(char_length(trim(name)) between 1 and 160),
  contact_person text, phone text, email text, address text, registration_number text, notes text,
  active boolean not null default true,
  opening_balance numeric(14,2) not null default 0,
  current_balance numeric(14,2) not null default 0,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(business_id,id)
);
create index suppliers_business_name_idx on public.suppliers(business_id,lower(name));
create index suppliers_business_active_idx on public.suppliers(business_id,active);

create table public.purchase_orders (
  id uuid primary key default gen_random_uuid(), business_id uuid not null,
  supplier_id uuid not null, order_number text not null unique, request_key uuid not null,
  supplier_name text not null, supplier_contact text, supplier_phone text, supplier_email text, supplier_address text, supplier_registration_number text,
  status text not null check(status in ('draft','ordered','partially_received','received','cancelled')),
  subtotal numeric(14,2) not null check(subtotal>=0), discount_amount numeric(14,2) not null default 0 check(discount_amount>=0),
  tax_amount numeric(14,2) not null default 0 check(tax_amount>=0), total numeric(14,2) not null check(total>=0), currency char(3) not null,
  expected_delivery_date date, notes text, created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), cancelled_at timestamptz,
  unique(business_id,id), unique(business_id,request_key),
  foreign key(business_id,supplier_id) references public.suppliers(business_id,id)
);
create index purchase_orders_business_created_idx on public.purchase_orders(business_id,created_at desc);
create index purchase_orders_supplier_idx on public.purchase_orders(business_id,supplier_id,created_at desc);
create table public.purchase_order_items (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, purchase_order_id uuid not null,
  product_id uuid not null, product_name text not null, product_sku text not null, unit text not null,
  ordered_quantity numeric(14,3) not null check(ordered_quantity>0), received_quantity numeric(14,3) not null default 0 check(received_quantity>=0 and received_quantity<=ordered_quantity),
  unit_cost numeric(14,2) not null check(unit_cost>=0), line_subtotal numeric(14,2) not null check(line_subtotal>=0),
  line_discount numeric(14,2) not null default 0 check(line_discount>=0), tax_details jsonb not null default '[]'::jsonb check(jsonb_typeof(tax_details)='array'),
  tax_amount numeric(14,2) not null default 0 check(tax_amount>=0), line_total numeric(14,2) not null check(line_total>=0), created_at timestamptz not null default now(),
  unique(business_id,id), foreign key(business_id,purchase_order_id) references public.purchase_orders(business_id,id),
  foreign key(business_id,product_id) references public.products(business_id,id)
);
create index purchase_order_items_order_idx on public.purchase_order_items(business_id,purchase_order_id);

create table public.purchase_invoices (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, supplier_id uuid not null,
  purchase_order_id uuid, invoice_number text not null unique, request_key uuid not null, supplier_reference text,
  supplier_name text not null, supplier_contact text, supplier_phone text, supplier_email text, supplier_address text, supplier_registration_number text,
  invoice_date date not null, due_date date, notes text,
  status text not null default 'due' check(status in ('due','partially_paid','paid','partially_returned','returned')),
  subtotal numeric(14,2) not null check(subtotal>=0), discount_amount numeric(14,2) not null default 0 check(discount_amount>=0),
  tax_amount numeric(14,2) not null default 0 check(tax_amount>=0), total numeric(14,2) not null check(total>=0),
  paid_amount numeric(14,2) not null default 0 check(paid_amount>=0), returned_amount numeric(14,2) not null default 0 check(returned_amount>=0),
  currency char(3) not null, created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  due_amount numeric(14,2) generated always as (greatest(total-paid_amount-returned_amount,0)) stored,
  unique(business_id,id), unique(business_id,request_key),
  foreign key(business_id,supplier_id) references public.suppliers(business_id,id),
  foreign key(business_id,purchase_order_id) references public.purchase_orders(business_id,id)
);
create index purchase_invoices_business_created_idx on public.purchase_invoices(business_id,invoice_date desc);
create index purchase_invoices_supplier_idx on public.purchase_invoices(business_id,supplier_id,invoice_date desc);
create index purchase_invoices_order_idx on public.purchase_invoices(business_id,purchase_order_id) where purchase_order_id is not null;
create table public.purchase_invoice_items (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, purchase_invoice_id uuid not null,
  purchase_order_item_id uuid, product_id uuid not null, product_name text not null, product_sku text not null, unit text not null,
  invoiced_quantity numeric(14,3) not null check(invoiced_quantity>0), received_quantity numeric(14,3) not null default 0 check(received_quantity>=0 and received_quantity<=invoiced_quantity),
  unit_cost numeric(14,2) not null check(unit_cost>=0), line_subtotal numeric(14,2) not null check(line_subtotal>=0),
  line_discount numeric(14,2) not null default 0 check(line_discount>=0), tax_details jsonb not null default '[]'::jsonb check(jsonb_typeof(tax_details)='array'),
  tax_amount numeric(14,2) not null default 0 check(tax_amount>=0), line_total numeric(14,2) not null check(line_total>=0), created_at timestamptz not null default now(),
  unique(business_id,id), foreign key(business_id,purchase_invoice_id) references public.purchase_invoices(business_id,id),
  foreign key(business_id,purchase_order_item_id) references public.purchase_order_items(business_id,id),
  foreign key(business_id,product_id) references public.products(business_id,id)
);
create index purchase_invoice_items_invoice_idx on public.purchase_invoice_items(business_id,purchase_invoice_id);

create table public.purchase_receipts (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, supplier_id uuid not null,
  purchase_order_id uuid, purchase_invoice_id uuid, receipt_number text not null unique, request_key uuid not null,
  supplier_name text not null, source_type text not null check(source_type in ('order','invoice')),
  received_by uuid not null references auth.users(id), notes text, created_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,request_key),
  check((source_type='order' and purchase_order_id is not null and purchase_invoice_id is null) or (source_type='invoice' and purchase_invoice_id is not null and purchase_order_id is null)),
  foreign key(business_id,supplier_id) references public.suppliers(business_id,id),
  foreign key(business_id,purchase_order_id) references public.purchase_orders(business_id,id),
  foreign key(business_id,purchase_invoice_id) references public.purchase_invoices(business_id,id)
);
create index purchase_receipts_order_idx on public.purchase_receipts(business_id,purchase_order_id,created_at desc);
create index purchase_receipts_invoice_idx on public.purchase_receipts(business_id,purchase_invoice_id,created_at desc);
create table public.purchase_receipt_items (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, receipt_id uuid not null,
  purchase_order_item_id uuid, purchase_invoice_item_id uuid, product_id uuid not null, product_name text not null,
  product_sku text not null, unit text not null, batch_id uuid, batch_number text, expiry_date date,
  quantity numeric(14,3) not null check(quantity>0), unit_cost numeric(14,2) not null check(unit_cost>=0),
  created_at timestamptz not null default now(), unique(business_id,id),
  check((purchase_order_item_id is not null and purchase_invoice_item_id is null) or (purchase_order_item_id is null and purchase_invoice_item_id is not null)),
  foreign key(business_id,receipt_id) references public.purchase_receipts(business_id,id),
  foreign key(business_id,purchase_order_item_id) references public.purchase_order_items(business_id,id),
  foreign key(business_id,purchase_invoice_item_id) references public.purchase_invoice_items(business_id,id),
  foreign key(business_id,product_id) references public.products(business_id,id),
  foreign key(business_id,product_id,batch_id) references public.product_batches(business_id,product_id,id)
);
create index purchase_receipt_items_receipt_idx on public.purchase_receipt_items(business_id,receipt_id);
create index purchase_receipt_items_order_item_idx on public.purchase_receipt_items(business_id,purchase_order_item_id) where purchase_order_item_id is not null;
create index purchase_receipt_items_invoice_item_idx on public.purchase_receipt_items(business_id,purchase_invoice_item_id) where purchase_invoice_item_id is not null;

create table public.purchase_payments (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, purchase_invoice_id uuid not null,
  request_key uuid not null, method text not null check(method in ('cash','bank_transfer','card','upi','other')), method_label text,
  amount numeric(14,2) not null check(amount>0), reference text, created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  foreign key(business_id,purchase_invoice_id) references public.purchase_invoices(business_id,id), unique(business_id,request_key)
);
create index purchase_payments_invoice_idx on public.purchase_payments(business_id,purchase_invoice_id,created_at);

create table public.purchase_returns (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, supplier_id uuid not null,
  purchase_invoice_id uuid, request_key uuid not null, return_number text not null unique, supplier_name text not null,
  supplier_credit_reference text, settlement_type text not null check(settlement_type in ('supplier_credit','refund')),
  total_amount numeric(14,2) not null check(total_amount>=0), reason text not null, created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,request_key),
  foreign key(business_id,supplier_id) references public.suppliers(business_id,id),
  foreign key(business_id,purchase_invoice_id) references public.purchase_invoices(business_id,id)
);
create index purchase_returns_supplier_idx on public.purchase_returns(business_id,supplier_id,created_at desc);
create table public.purchase_return_items (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, return_id uuid not null,
  receipt_item_id uuid not null, product_id uuid not null, product_name text not null, batch_id uuid,
  quantity numeric(14,3) not null check(quantity>0), unit_cost numeric(14,2) not null check(unit_cost>=0), line_total numeric(14,2) not null check(line_total>=0),
  reason text not null, created_at timestamptz not null default now(), foreign key(business_id,return_id) references public.purchase_returns(business_id,id),
  foreign key(business_id,receipt_item_id) references public.purchase_receipt_items(business_id,id),
  foreign key(business_id,product_id) references public.products(business_id,id),
  foreign key(business_id,product_id,batch_id) references public.product_batches(business_id,product_id,id)
);
create index purchase_return_items_return_idx on public.purchase_return_items(business_id,return_id);
create index purchase_return_items_receipt_idx on public.purchase_return_items(business_id,receipt_item_id);

create table public.supplier_ledger_entries (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, supplier_id uuid not null,
  source_type text not null check(source_type in ('opening_balance','purchase_invoice','payment','purchase_return','adjustment')),
  source_id uuid not null, entry_type text not null check(entry_type in ('opening_balance','invoice','payment','purchase_return','adjustment')),
  amount numeric(14,2) not null check(amount<>0), balance_after numeric(14,2) not null,
  reference text, description text not null, created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  foreign key(business_id,supplier_id) references public.suppliers(business_id,id), unique(business_id,source_type,source_id,entry_type)
);
create index supplier_ledger_supplier_date_idx on public.supplier_ledger_entries(business_id,supplier_id,created_at,id);

alter table public.suppliers enable row level security;
alter table public.purchase_orders enable row level security;
alter table public.purchase_order_items enable row level security;
alter table public.purchase_invoices enable row level security;
alter table public.purchase_invoice_items enable row level security;
alter table public.purchase_receipts enable row level security;
alter table public.purchase_receipt_items enable row level security;
alter table public.purchase_payments enable row level security;
alter table public.purchase_returns enable row level security;
alter table public.purchase_return_items enable row level security;
alter table public.supplier_ledger_entries enable row level security;
create policy "members read suppliers" on public.suppliers for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase orders" on public.purchase_orders for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase order items" on public.purchase_order_items for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase invoices" on public.purchase_invoices for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase invoice items" on public.purchase_invoice_items for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase receipts" on public.purchase_receipts for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase receipt items" on public.purchase_receipt_items for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase payments" on public.purchase_payments for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase returns" on public.purchase_returns for select to authenticated using(public.is_business_member(business_id));
create policy "members read purchase return items" on public.purchase_return_items for select to authenticated using(public.is_business_member(business_id));
create policy "members read supplier ledger" on public.supplier_ledger_entries for select to authenticated using(public.is_business_member(business_id));
grant select on public.suppliers,public.purchase_orders,public.purchase_order_items,public.purchase_invoices,public.purchase_invoice_items,
  public.purchase_receipts,public.purchase_receipt_items,public.purchase_payments,public.purchase_returns,public.purchase_return_items,public.supplier_ledger_entries to authenticated;

create or replace function public.get_business_supplier_summary(p_business_id uuid,p_supplier_id uuid)
returns table(purchase_total numeric,paid_total numeric,outstanding_invoices numeric,account_balance numeric)
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.is_business_member(p_business_id) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.suppliers s where s.business_id=p_business_id and s.id=p_supplier_id) then raise exception 'Supplier not found'; end if;
  return query select coalesce(sum(i.total),0)::numeric(14,2),coalesce(sum(i.paid_amount),0)::numeric(14,2),coalesce(sum(i.due_amount),0)::numeric(14,2),
    (select s.current_balance from public.suppliers s where s.business_id=p_business_id and s.id=p_supplier_id)::numeric(14,2)
  from public.purchase_invoices i where i.business_id=p_business_id and i.supplier_id=p_supplier_id;
end $$;
revoke all on function public.get_business_supplier_summary(uuid,uuid) from public;
grant execute on function public.get_business_supplier_summary(uuid,uuid) to authenticated;

create or replace function public.post_supplier_ledger_entry(
  p_business_id uuid,p_supplier_id uuid,p_source_type text,p_source_id uuid,p_entry_type text,p_amount numeric,p_reference text,p_description text
) returns uuid language plpgsql security definer set search_path='' as $$
declare supplier public.suppliers; entry_id uuid; new_balance numeric(14,2);
begin
  select * into supplier from public.suppliers s where s.business_id=p_business_id and s.id=p_supplier_id for update;
  if not found then raise exception 'Supplier not found'; end if;
  if p_amount is null or p_amount=0 then return null; end if;
  select l.id into entry_id from public.supplier_ledger_entries l where l.business_id=p_business_id and l.source_type=p_source_type and l.source_id=p_source_id and l.entry_type=p_entry_type;
  if entry_id is not null then return entry_id; end if;
  new_balance:=round(supplier.current_balance+p_amount,2);
  insert into public.supplier_ledger_entries(business_id,supplier_id,source_type,source_id,entry_type,amount,balance_after,reference,description,created_by,created_at)
  values(p_business_id,p_supplier_id,p_source_type,p_source_id,p_entry_type,p_amount,new_balance,nullif(trim(p_reference),''),p_description,(select auth.uid()),clock_timestamp()) returning id into entry_id;
  update public.suppliers set current_balance=new_balance,updated_at=now() where business_id=p_business_id and id=p_supplier_id;
  return entry_id;
end $$;
revoke all on function public.post_supplier_ledger_entry(uuid,uuid,text,uuid,text,numeric,text,text) from public;

create or replace function public.save_business_supplier(
  p_business_id uuid,p_supplier_id uuid,p_name text,p_contact_person text,p_phone text,p_email text,p_address text,p_registration_number text,p_notes text,p_opening_balance numeric
) returns uuid language plpgsql security definer set search_path='' as $$
declare supplier_id uuid; current_supplier public.suppliers;
begin
  if not public.has_business_role(p_business_id,array['owner','manager']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='suppliers' and enabled) then raise exception 'Suppliers module is disabled'; end if;
  if length(trim(coalesce(p_name,''))) not between 1 and 160 or length(coalesce(p_contact_person,''))>160 or length(coalesce(p_phone,''))>32 or length(coalesce(p_email,''))>254 or length(coalesce(p_address,''))>500 or length(coalesce(p_registration_number,''))>80 or length(coalesce(p_notes,''))>2000 then raise exception 'Invalid supplier details'; end if;
  if nullif(trim(p_email),'') is not null and p_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' then raise exception 'Enter a valid supplier email'; end if;
  if p_supplier_id is null then
    if p_opening_balance is null or abs(p_opening_balance)>999999999999.99 or p_opening_balance<>round(p_opening_balance,2) then raise exception 'Invalid opening balance'; end if;
    insert into public.suppliers(business_id,name,contact_person,phone,email,address,registration_number,notes,opening_balance,current_balance)
    values(p_business_id,trim(p_name),nullif(trim(p_contact_person),''),nullif(trim(p_phone),''),nullif(lower(trim(p_email)),''),nullif(trim(p_address),''),nullif(trim(p_registration_number),''),nullif(trim(p_notes),''),p_opening_balance,p_opening_balance) returning id into supplier_id;
    if p_opening_balance<>0 then
      insert into public.supplier_ledger_entries(business_id,supplier_id,source_type,source_id,entry_type,amount,balance_after,description,created_by)
      values(p_business_id,supplier_id,'opening_balance',supplier_id,'opening_balance',p_opening_balance,p_opening_balance,'Opening supplier balance',(select auth.uid()));
    end if;
  else
    select * into current_supplier from public.suppliers s where s.business_id=p_business_id and s.id=p_supplier_id for update;
    if not found then raise exception 'Supplier not found'; end if;
    update public.suppliers set name=trim(p_name),contact_person=nullif(trim(p_contact_person),''),phone=nullif(trim(p_phone),''),email=nullif(lower(trim(p_email)),''),address=nullif(trim(p_address),''),registration_number=nullif(trim(p_registration_number),''),notes=nullif(trim(p_notes),''),updated_at=now()
      where business_id=p_business_id and id=p_supplier_id returning id into supplier_id;
  end if;
  return supplier_id;
end $$;
revoke all on function public.save_business_supplier(uuid,uuid,text,text,text,text,text,text,text,numeric) from public;
grant execute on function public.save_business_supplier(uuid,uuid,text,text,text,text,text,text,text,numeric) to authenticated;

create or replace function public.set_business_supplier_active(p_business_id uuid,p_supplier_id uuid,p_active boolean)
returns void language plpgsql security definer set search_path='' as $$
begin
  if not public.has_business_role(p_business_id,array['owner','manager']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='suppliers' and enabled) then raise exception 'Suppliers module is disabled'; end if;
  update public.suppliers set active=p_active,updated_at=now() where business_id=p_business_id and id=p_supplier_id;
  if not found then raise exception 'Supplier not found'; end if;
end $$;
revoke all on function public.set_business_supplier_active(uuid,uuid,boolean) from public;
grant execute on function public.set_business_supplier_active(uuid,uuid,boolean) to authenticated;

create or replace function public.create_purchase_order(
  p_business_id uuid,p_supplier_id uuid,p_request_key uuid,p_items jsonb,p_discount_amount numeric,p_tax_rate_ids uuid[],p_expected_delivery_date date,p_notes text,p_as_draft boolean
) returns uuid language plpgsql security definer set search_path='' as $$
declare caller_role text; supplier public.suppliers; business public.businesses; order_id uuid; order_number text; item jsonb; product record; item_id uuid;
  qty numeric; cost numeric; gross numeric; subtotal numeric:=0; discount numeric:=0; tax_total numeric:=0; tax_amount numeric; allocated_discount numeric; base numeric; line_total numeric:=0;
  line_count integer; line_index integer:=0; discount_remaining numeric; tax_details jsonb; tax record; items_snapshot jsonb:='[]'::jsonb; request_found uuid;
begin
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','accountant','inventory') then raise exception 'Not authorized to create purchase orders'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='purchases' and enabled) or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='suppliers' and enabled) or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'Purchases, suppliers and products modules must be enabled'; end if;
  if p_request_key is null then raise exception 'Request key is required'; end if;
  select id into request_found from public.purchase_orders where business_id=p_business_id and request_key=p_request_key;
  if request_found is not null then return request_found; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text||p_request_key::text,0));
  select id into request_found from public.purchase_orders where business_id=p_business_id and request_key=p_request_key;
  if request_found is not null then return request_found; end if;
  if p_items is null or jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Purchase items must be an array'; end if;
  if jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>100 then raise exception 'Add one to 100 purchase items'; end if;
  if p_discount_amount is null or p_discount_amount<0 or p_discount_amount<>round(p_discount_amount,2) or length(coalesce(p_notes,''))>2000 then raise exception 'Invalid purchase order details'; end if;
  select * into supplier from public.suppliers s where s.business_id=p_business_id and s.id=p_supplier_id and s.active for update;
  if not found then raise exception 'Select an active supplier'; end if;
  select * into business from public.businesses b where b.id=p_business_id and b.archived_at is null;
  if not found then raise exception 'Business not found'; end if;
  if coalesce(cardinality(p_tax_rate_ids),0)>0 and (select count(*) from public.business_tax_rates r where r.business_id=p_business_id and r.active and r.id=any(p_tax_rate_ids))<>cardinality(p_tax_rate_ids) then raise exception 'A tax rate is not available'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as x(value) group by (value->>'product_id')::uuid having count(*)>1) then raise exception 'A product may only appear once per order'; end if;
  select count(*) into line_count from jsonb_array_elements(p_items);
  for item in select value from jsonb_array_elements(p_items) order by value->>'product_id' loop
    qty:=(item->>'quantity')::numeric; cost:=(item->>'unit_cost')::numeric;
    if qty is null or qty<=0 or qty<>round(qty,3) or cost is null or cost<0 or cost<>round(cost,2) then raise exception 'Enter valid quantities and unit costs'; end if;
    select p.id,p.name,p.sku,p.unit into product from public.products p where p.business_id=p_business_id and p.id=(item->>'product_id')::uuid and p.active and p.archived_at is null for update;
    if not found then raise exception 'A product is unavailable'; end if;
    gross:=round(qty*cost,2); subtotal:=subtotal+gross;
    items_snapshot:=items_snapshot||jsonb_build_array(jsonb_build_object('product_id',product.id,'name',product.name,'sku',product.sku,'unit',product.unit,'quantity',qty,'unit_cost',cost,'gross',gross));
  end loop;
  if p_discount_amount>subtotal then raise exception 'Discount cannot exceed subtotal'; end if;
  discount:=p_discount_amount;discount_remaining:=discount;line_index:=0;
  for item in select value from jsonb_array_elements(items_snapshot) loop
    line_index:=line_index+1;gross:=(item->>'gross')::numeric;
    allocated_discount:=case when subtotal=0 then 0 when line_index=line_count then discount_remaining else round(discount*gross/subtotal,2) end;discount_remaining:=discount_remaining-allocated_discount;base:=gross-allocated_discount;tax_details:='[]'::jsonb;line_total:=base;
    for tax in select r.name,r.rate_percent from public.business_tax_rates r where r.business_id=p_business_id and r.active and r.id=any(coalesce(p_tax_rate_ids,'{}'::uuid[])) order by r.id loop
      tax_amount:=round(base*tax.rate_percent/100,2);tax_total:=tax_total+tax_amount;line_total:=line_total+tax_amount;tax_details:=tax_details||jsonb_build_array(jsonb_build_object('name',tax.name,'rate_percent',tax.rate_percent,'amount',tax_amount));
    end loop;
    items_snapshot:=jsonb_set(items_snapshot,array[(line_index-1)::text],item||jsonb_build_object('discount',allocated_discount,'tax_details',tax_details,'tax_amount',line_total-base,'total',line_total));
  end loop;
  order_number:='PO-'||to_char(now(),'YYYY')||'-'||lpad(nextval('public.purchase_order_number_seq')::text,9,'0');
  insert into public.purchase_orders(business_id,supplier_id,order_number,request_key,supplier_name,supplier_contact,supplier_phone,supplier_email,supplier_address,supplier_registration_number,status,subtotal,discount_amount,tax_amount,total,currency,expected_delivery_date,notes,created_by)
  values(p_business_id,supplier.id,order_number,p_request_key,supplier.name,supplier.contact_person,supplier.phone,supplier.email,supplier.address,supplier.registration_number,case when coalesce(p_as_draft,false) then 'draft' else 'ordered' end,subtotal,discount,tax_total,subtotal-discount+tax_total,business.currency,p_expected_delivery_date,nullif(trim(p_notes),''),(select auth.uid())) returning id into order_id;
  for item in select value from jsonb_array_elements(items_snapshot) loop
    insert into public.purchase_order_items(business_id,purchase_order_id,product_id,product_name,product_sku,unit,ordered_quantity,unit_cost,line_subtotal,line_discount,tax_details,tax_amount,line_total)
    values(p_business_id,order_id,(item->>'product_id')::uuid,item->>'name',item->>'sku',item->>'unit',(item->>'quantity')::numeric,(item->>'unit_cost')::numeric,(item->>'gross')::numeric,(item->>'discount')::numeric,item->'tax_details',(item->>'tax_amount')::numeric,(item->>'total')::numeric);
  end loop;
  return order_id;
end $$;
revoke all on function public.create_purchase_order(uuid,uuid,uuid,jsonb,numeric,uuid[],date,text,boolean) from public;
grant execute on function public.create_purchase_order(uuid,uuid,uuid,jsonb,numeric,uuid[],date,text,boolean) to authenticated;

create or replace function public.submit_purchase_order(p_business_id uuid,p_order_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare order_row public.purchase_orders; caller_role text;
begin
  select * into order_row from public.purchase_orders o where o.business_id=p_business_id and o.id=p_order_id for update;
  if not found then raise exception 'Purchase order not found'; end if;
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','accountant','inventory') then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='purchases' and enabled) then raise exception 'Purchases module is disabled'; end if;
  if order_row.status<>'draft' then raise exception 'Only draft orders can be submitted'; end if;
  update public.purchase_orders set status='ordered',updated_at=now() where business_id=p_business_id and id=p_order_id;
end $$;
revoke all on function public.submit_purchase_order(uuid,uuid) from public;
grant execute on function public.submit_purchase_order(uuid,uuid) to authenticated;

create or replace function public.cancel_purchase_order(p_business_id uuid,p_order_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare order_row public.purchase_orders; caller_role text;
begin
  select * into order_row from public.purchase_orders o where o.business_id=p_business_id and o.id=p_order_id for update;
  if not found then raise exception 'Purchase order not found'; end if;
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager') then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='purchases' and enabled) then raise exception 'Purchases module is disabled'; end if;
  if order_row.status not in ('draft','ordered','partially_received') then raise exception 'This purchase order cannot be cancelled'; end if;
  if exists(select 1 from public.purchase_invoices i where i.business_id=p_business_id and i.purchase_order_id=p_order_id) then raise exception 'An order with a supplier invoice cannot be cancelled'; end if;
  update public.purchase_orders set status='cancelled',cancelled_at=now(),updated_at=now() where business_id=p_business_id and id=p_order_id;
end $$;
revoke all on function public.cancel_purchase_order(uuid,uuid) from public;
grant execute on function public.cancel_purchase_order(uuid,uuid) to authenticated;

create or replace function public.create_supplier_purchase_invoice(
  p_business_id uuid,p_supplier_id uuid,p_purchase_order_id uuid,p_request_key uuid,p_supplier_reference text,
  p_invoice_date date,p_due_date date,p_items jsonb,p_discount_amount numeric,p_tax_rate_ids uuid[],p_notes text
) returns uuid language plpgsql security definer set search_path='' as $$
declare caller_role text; supplier public.suppliers; business public.businesses; order_row public.purchase_orders; invoice_id uuid; invoice_number text; item jsonb; product record; order_item public.purchase_order_items; item_id uuid;
  qty numeric; cost numeric; gross numeric; subtotal numeric:=0; discount numeric:=0; tax_total numeric:=0; tax_amount numeric; allocated_discount numeric; base numeric; line_total numeric;
  line_count integer; line_index integer:=0; discount_remaining numeric; tax_details jsonb; tax record; snapshot jsonb:='[]'::jsonb; existing_qty numeric; request_found uuid;
begin
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','accountant') then raise exception 'Not authorized to create supplier invoices'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='purchases' and enabled) or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='suppliers' and enabled) or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'Purchases, suppliers and products modules must be enabled'; end if;
  if p_request_key is null or p_invoice_date is null or (p_due_date is not null and p_due_date<p_invoice_date) or length(coalesce(p_supplier_reference,''))>120 or length(coalesce(p_notes,''))>2000 then raise exception 'Invalid invoice details'; end if;
  select id into request_found from public.purchase_invoices where business_id=p_business_id and request_key=p_request_key;
  if request_found is not null then return request_found; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text||p_request_key::text,0));
  select id into request_found from public.purchase_invoices where business_id=p_business_id and request_key=p_request_key;
  if request_found is not null then return request_found; end if;
  if p_items is null or jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Invoice items must be an array'; end if;
  if jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>100 then raise exception 'Add one to 100 invoice items'; end if;
  if p_discount_amount is null or p_discount_amount<0 or p_discount_amount<>round(p_discount_amount,2) then raise exception 'Invalid discount'; end if;
  select * into supplier from public.suppliers s where s.business_id=p_business_id and s.id=p_supplier_id and s.active for update;
  if not found then raise exception 'Select an active supplier'; end if;
  select * into business from public.businesses b where b.id=p_business_id and b.archived_at is null;
  if not found then raise exception 'Business not found'; end if;
  if p_purchase_order_id is not null then
    select * into order_row from public.purchase_orders o where o.business_id=p_business_id and o.id=p_purchase_order_id and o.supplier_id=p_supplier_id and o.status<>'cancelled' for update;
    if not found then raise exception 'Purchase order does not belong to this supplier'; end if;
  end if;
  if coalesce(cardinality(p_tax_rate_ids),0)>0 and (select count(*) from public.business_tax_rates r where r.business_id=p_business_id and r.active and r.id=any(p_tax_rate_ids))<>cardinality(p_tax_rate_ids) then raise exception 'A tax rate is not available'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as x(value) group by (value->>'product_id')::uuid having count(*)>1) then raise exception 'A product may only appear once per invoice'; end if;
  select count(*) into line_count from jsonb_array_elements(p_items);
  for item in select value from jsonb_array_elements(p_items) order by value->>'product_id' loop
    qty:=(item->>'quantity')::numeric; cost:=(item->>'unit_cost')::numeric;
    if qty is null or qty<=0 or qty<>round(qty,3) or cost is null or cost<0 or cost<>round(cost,2) then raise exception 'Enter valid quantities and unit costs'; end if;
    select p.id,p.name,p.sku,p.unit into product from public.products p where p.business_id=p_business_id and p.id=(item->>'product_id')::uuid and p.active and p.archived_at is null for update;
    if not found then raise exception 'A product is unavailable'; end if;
    if p_purchase_order_id is not null then
      if nullif(item->>'purchase_order_item_id','') is null then raise exception 'Select the matching purchase order item'; end if;
      select * into order_item from public.purchase_order_items oi where oi.business_id=p_business_id and oi.purchase_order_id=p_purchase_order_id and oi.id=(item->>'purchase_order_item_id')::uuid and oi.product_id=product.id for update;
      if not found then raise exception 'Invoice item does not match the purchase order'; end if;
      select coalesce(sum(ii.invoiced_quantity),0) into existing_qty from public.purchase_invoice_items ii join public.purchase_invoices pi on pi.business_id=ii.business_id and pi.id=ii.purchase_invoice_id where ii.business_id=p_business_id and ii.purchase_order_item_id=order_item.id;
      if qty>order_item.ordered_quantity-existing_qty then raise exception 'Invoice quantity exceeds the remaining order quantity'; end if;
    end if;
    gross:=round(qty*cost,2);subtotal:=subtotal+gross;
    snapshot:=snapshot||jsonb_build_array(jsonb_build_object('product_id',product.id,'order_item_id',order_item.id,'name',product.name,'sku',product.sku,'unit',product.unit,'quantity',qty,'unit_cost',cost,'gross',gross));
  end loop;
  if p_discount_amount>subtotal then raise exception 'Discount cannot exceed subtotal'; end if;
  discount:=p_discount_amount;discount_remaining:=discount;line_index:=0;
  for item in select value from jsonb_array_elements(snapshot) loop
    line_index:=line_index+1;gross:=(item->>'gross')::numeric;allocated_discount:=case when subtotal=0 then 0 when line_index=line_count then discount_remaining else round(discount*gross/subtotal,2) end;discount_remaining:=discount_remaining-allocated_discount;base:=gross-allocated_discount;tax_details:='[]'::jsonb;line_total:=base;
    for tax in select r.name,r.rate_percent from public.business_tax_rates r where r.business_id=p_business_id and r.active and r.id=any(coalesce(p_tax_rate_ids,'{}'::uuid[])) order by r.id loop
      tax_amount:=round(base*tax.rate_percent/100,2);tax_total:=tax_total+tax_amount;line_total:=line_total+tax_amount;tax_details:=tax_details||jsonb_build_array(jsonb_build_object('name',tax.name,'rate_percent',tax.rate_percent,'amount',tax_amount));
    end loop;
    snapshot:=jsonb_set(snapshot,array[(line_index-1)::text],item||jsonb_build_object('discount',allocated_discount,'tax_details',tax_details,'tax_amount',line_total-base,'total',line_total));
  end loop;
  invoice_number:='PIN-'||to_char(now(),'YYYY')||'-'||lpad(nextval('public.purchase_invoice_number_seq')::text,9,'0');
  insert into public.purchase_invoices(business_id,supplier_id,purchase_order_id,invoice_number,request_key,supplier_reference,supplier_name,supplier_contact,supplier_phone,supplier_email,supplier_address,supplier_registration_number,invoice_date,due_date,notes,status,subtotal,discount_amount,tax_amount,total,currency,created_by)
  values(p_business_id,supplier.id,p_purchase_order_id,invoice_number,p_request_key,nullif(trim(p_supplier_reference),''),supplier.name,supplier.contact_person,supplier.phone,supplier.email,supplier.address,supplier.registration_number,p_invoice_date,p_due_date,nullif(trim(p_notes),''),case when subtotal-discount+tax_total=0 then 'paid' else 'due' end,subtotal,discount,tax_total,subtotal-discount+tax_total,business.currency,(select auth.uid())) returning id into invoice_id;
  for item in select value from jsonb_array_elements(snapshot) loop
    insert into public.purchase_invoice_items(business_id,purchase_invoice_id,purchase_order_item_id,product_id,product_name,product_sku,unit,invoiced_quantity,unit_cost,line_subtotal,line_discount,tax_details,tax_amount,line_total)
    values(p_business_id,invoice_id,nullif(item->>'order_item_id','')::uuid,(item->>'product_id')::uuid,item->>'name',item->>'sku',item->>'unit',(item->>'quantity')::numeric,(item->>'unit_cost')::numeric,(item->>'gross')::numeric,(item->>'discount')::numeric,item->'tax_details',(item->>'tax_amount')::numeric,(item->>'total')::numeric) returning id into item_id;
  end loop;
  perform public.post_supplier_ledger_entry(p_business_id,supplier.id,'purchase_invoice',invoice_id,'invoice',subtotal-discount+tax_total,invoice_number,'Supplier invoice '||invoice_number);
  return invoice_id;
end $$;
revoke all on function public.create_supplier_purchase_invoice(uuid,uuid,uuid,uuid,text,date,date,jsonb,numeric,uuid[],text) from public;
grant execute on function public.create_supplier_purchase_invoice(uuid,uuid,uuid,uuid,text,date,date,jsonb,numeric,uuid[],text) to authenticated;

create or replace function public.receive_supplier_goods(p_business_id uuid,p_source_type text,p_source_id uuid,p_request_key uuid,p_lines jsonb,p_notes text)
returns uuid language plpgsql security definer set search_path='' as $$
declare caller_role text; supplier_id uuid; source_row record; header_id uuid; receipt_number text; line jsonb; source_item record; product record; order_row public.purchase_orders; invoice_row public.purchase_invoices;
  qty numeric; actual_cost numeric; remaining numeric; batch_id uuid; existing_batch public.product_batches; warehouse_id uuid; receipt_item_id uuid; received_sum numeric; order_item public.purchase_order_items; linked_order_id uuid;
begin
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','inventory') then raise exception 'Not authorized to receive stock'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='purchases' and enabled) or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled) then raise exception 'Purchases and inventory modules must be enabled'; end if;
  if p_request_key is null or p_source_type is null or p_source_type not in ('order','invoice') or length(coalesce(p_notes,''))>2000 then raise exception 'Invalid receiving details'; end if;
  select id into header_id from public.purchase_receipts where business_id=p_business_id and request_key=p_request_key;
  if header_id is not null then return header_id; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text||p_request_key::text,0));
  select id into header_id from public.purchase_receipts where business_id=p_business_id and request_key=p_request_key;
  if header_id is not null then return header_id; end if;
  if p_lines is null or jsonb_typeof(p_lines) is distinct from 'array' then raise exception 'Received items must be an array'; end if;
  if jsonb_array_length(p_lines)<1 or jsonb_array_length(p_lines)>100 then raise exception 'Select one or more received items'; end if;
  if p_source_type='order' then
    select * into order_row from public.purchase_orders o where o.business_id=p_business_id and o.id=p_source_id for update;
    if not found or order_row.status not in ('ordered','partially_received') then raise exception 'This order is not open for receiving'; end if;
    supplier_id:=order_row.supplier_id;
  else
    select * into invoice_row from public.purchase_invoices i where i.business_id=p_business_id and i.id=p_source_id for update;
    if not found then raise exception 'Supplier invoice not found'; end if;
    supplier_id:=invoice_row.supplier_id;
  end if;
  if exists(select 1 from jsonb_array_elements(p_lines) as x(value) group by (value->>'source_item_id')::uuid having count(*)>1) then raise exception 'Each purchase item may only be received once per receipt'; end if;
  insert into public.purchase_receipts(business_id,supplier_id,purchase_order_id,purchase_invoice_id,receipt_number,request_key,supplier_name,source_type,received_by,notes)
  values(p_business_id,supplier_id,case when p_source_type='order' then p_source_id end,case when p_source_type='invoice' then p_source_id end,'GR-'||to_char(now(),'YYYY')||'-'||lpad(nextval('public.goods_receipt_number_seq')::text,9,'0'),p_request_key,case when p_source_type='order' then order_row.supplier_name else invoice_row.supplier_name end,p_source_type,(select auth.uid()),nullif(trim(p_notes),'')) returning id,receipt_number into header_id,receipt_number;
  insert into public.warehouses(business_id,name) values(p_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse_id;
  for line in select value from jsonb_array_elements(p_lines) loop
    qty:=(line->>'quantity')::numeric;actual_cost:=(line->>'unit_cost')::numeric;
    if qty is null or qty<=0 or qty<>round(qty,3) or actual_cost is null or actual_cost<0 or actual_cost<>round(actual_cost,2) then raise exception 'Enter valid received quantities and actual costs'; end if;
    if p_source_type='order' then
      select oi.id,oi.product_id,oi.product_name,oi.product_sku,oi.unit,oi.ordered_quantity-oi.received_quantity as remaining into source_item from public.purchase_order_items oi where oi.business_id=p_business_id and oi.purchase_order_id=p_source_id and oi.id=(line->>'source_item_id')::uuid for update;
    else
      select ii.id,ii.product_id,ii.product_name,ii.product_sku,ii.unit,ii.purchase_order_item_id,
        least(ii.invoiced_quantity-ii.received_quantity,coalesce(oi.ordered_quantity-oi.received_quantity,ii.invoiced_quantity-ii.received_quantity)) as remaining
      into source_item from public.purchase_invoice_items ii left join public.purchase_order_items oi on oi.business_id=ii.business_id and oi.id=ii.purchase_order_item_id
      where ii.business_id=p_business_id and ii.purchase_invoice_id=p_source_id and ii.id=(line->>'source_item_id')::uuid for update of ii;
      if found and source_item.purchase_order_item_id is not null then
        select * into order_item from public.purchase_order_items oi where oi.business_id=p_business_id and oi.id=source_item.purchase_order_item_id for update;
        if not found then raise exception 'Linked purchase order item not found'; end if;
        source_item.remaining:=least(source_item.remaining,order_item.ordered_quantity-order_item.received_quantity);
      end if;
    end if;
    if not found then raise exception 'Received item does not belong to this purchase'; end if;
    if qty>source_item.remaining then raise exception 'Received quantity exceeds the outstanding ordered or invoiced quantity'; end if;
    select p.id,b.business_type,p.purchase_price into product from public.products p join public.businesses b on b.id=p.business_id where p.business_id=p_business_id and p.id=source_item.product_id and p.active and p.archived_at is null for update of p;
    if not found then raise exception 'A product is unavailable'; end if;
    batch_id:=null;
    if product.business_type='pharmacy' then
      if length(trim(coalesce(line->>'batch_number','')))=0 or nullif(line->>'expiry_date','') is null then raise exception 'Pharmacy receipts require a batch number and expiry date'; end if;
    end if;
    if nullif(trim(line->>'batch_number'),'') is not null then
      insert into public.product_batches(business_id,product_id,batch_number,expiry_date)
      values(p_business_id,product.id,trim(line->>'batch_number'),nullif(line->>'expiry_date','')::date) on conflict(business_id,product_id,batch_number) do nothing returning id into batch_id;
      if batch_id is null then
        select * into existing_batch from public.product_batches b where b.business_id=p_business_id and b.product_id=product.id and b.batch_number=trim(line->>'batch_number') for update;
        if existing_batch.expiry_date is distinct from nullif(line->>'expiry_date','')::date then raise exception 'Batch number already exists with a different expiry date'; end if;
        batch_id:=existing_batch.id;
      end if;
    end if;
    insert into public.purchase_receipt_items(business_id,receipt_id,purchase_order_item_id,purchase_invoice_item_id,product_id,product_name,product_sku,unit,batch_id,batch_number,expiry_date,quantity,unit_cost)
    values(p_business_id,header_id,case when p_source_type='order' then source_item.id end,case when p_source_type='invoice' then source_item.id end,product.id,source_item.product_name,source_item.product_sku,source_item.unit,batch_id,nullif(trim(line->>'batch_number'),''),nullif(line->>'expiry_date','')::date,qty,actual_cost) returning id into receipt_item_id;
    insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key)
    values(p_business_id,product.id,warehouse_id,batch_id,qty,actual_cost,'purchase','Received on '||receipt_number,(select auth.uid()),receipt_item_id);
    update public.products set purchase_price=actual_cost,updated_at=now() where business_id=p_business_id and id=product.id;
    if p_source_type='order' then update public.purchase_order_items set received_quantity=received_quantity+qty where business_id=p_business_id and id=source_item.id;
    else
      update public.purchase_invoice_items set received_quantity=received_quantity+qty where business_id=p_business_id and id=source_item.id;
      if source_item.purchase_order_item_id is not null then update public.purchase_order_items set received_quantity=received_quantity+qty where business_id=p_business_id and id=source_item.purchase_order_item_id; end if;
    end if;
  end loop;
  linked_order_id:=case when p_source_type='order' then p_source_id else invoice_row.purchase_order_id end;
  if linked_order_id is not null then
    select coalesce(sum(oi.received_quantity),0),coalesce(sum(oi.ordered_quantity),0) into received_sum,remaining from public.purchase_order_items oi where oi.business_id=p_business_id and oi.purchase_order_id=linked_order_id;
    update public.purchase_orders set status=case when received_sum>=remaining then 'received' else 'partially_received' end,updated_at=now() where business_id=p_business_id and id=linked_order_id;
  end if;
  return header_id;
end $$;
revoke all on function public.receive_supplier_goods(uuid,text,uuid,uuid,jsonb,text) from public;
grant execute on function public.receive_supplier_goods(uuid,text,uuid,uuid,jsonb,text) to authenticated;

create or replace function public.record_supplier_payment(p_business_id uuid,p_invoice_id uuid,p_request_key uuid,p_method text,p_method_label text,p_amount numeric,p_reference text)
returns uuid language plpgsql security definer set search_path='' as $$
declare caller_role text; invoice public.purchase_invoices; payment_id uuid;
begin
  select * into invoice from public.purchase_invoices i where i.business_id=p_business_id and i.id=p_invoice_id for update;
  if not found then raise exception 'Supplier invoice not found'; end if;
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','accountant') then raise exception 'Not authorized to record supplier payments'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='purchases' and enabled) or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='payments' and enabled) then raise exception 'Purchases and payments modules must be enabled'; end if;
  select id into payment_id from public.purchase_payments where business_id=p_business_id and request_key=p_request_key;
  if payment_id is not null then return payment_id; end if;
  if p_request_key is null or p_method is null or p_method not in ('cash','bank_transfer','card','upi','other') or p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'Invalid supplier payment'; end if;
  if p_method='other' and length(trim(coalesce(p_method_label,'')))=0 then raise exception 'Name the other payment method'; end if;
  if length(coalesce(p_reference,''))>160 then raise exception 'Payment reference is too long'; end if;
  if p_amount>invoice.due_amount then raise exception 'Payment exceeds the outstanding invoice balance'; end if;
  insert into public.purchase_payments(business_id,purchase_invoice_id,request_key,method,method_label,amount,reference,created_by)
  values(p_business_id,p_invoice_id,p_request_key,p_method,nullif(trim(p_method_label),''),p_amount,nullif(trim(p_reference),''),(select auth.uid())) returning id into payment_id;
  update public.purchase_invoices set paid_amount=paid_amount+p_amount,status=case when paid_amount+p_amount+returned_amount>=total then case when returned_amount>0 then 'partially_returned' else 'paid' end else 'partially_paid' end where business_id=p_business_id and id=p_invoice_id;
  perform public.post_supplier_ledger_entry(p_business_id,invoice.supplier_id,'payment',payment_id,'payment',-p_amount,coalesce(nullif(trim(p_reference),''),'Payment'),'Payment for supplier invoice '||invoice.invoice_number);
  return payment_id;
end $$;
revoke all on function public.record_supplier_payment(uuid,uuid,uuid,text,text,numeric,text) from public;
grant execute on function public.record_supplier_payment(uuid,uuid,uuid,text,text,numeric,text) to authenticated;

create or replace function public.return_supplier_goods(p_business_id uuid,p_request_key uuid,p_supplier_id uuid,p_purchase_invoice_id uuid,p_items jsonb,p_reason text,p_settlement_type text,p_credit_reference text)
returns uuid language plpgsql security definer set search_path='' as $$
declare caller_role text; supplier public.suppliers; invoice public.purchase_invoices; invoice_line public.purchase_invoice_items; return_id uuid; return_number text; item jsonb; receipt_item public.purchase_receipt_items; product record;
  qty numeric; remaining numeric; actual_stock numeric; value numeric; total_value numeric:=0; ret_lines jsonb:='[]'::jsonb; warehouse_id uuid; line_id uuid; rolled_invoice boolean:=false;
  invoice_received_qty numeric; invoice_returned_qty numeric; invoice_returned_value numeric;
begin
  if p_request_key is null or length(trim(coalesce(p_reason,'')))<2 or length(coalesce(p_reason,''))>500 or p_settlement_type is null or p_settlement_type not in ('supplier_credit','refund') or length(coalesce(p_credit_reference,''))>120 then raise exception 'Invalid return details'; end if;
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','inventory','accountant') then raise exception 'Not authorized to return supplier goods'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='purchases' and enabled) or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled) then raise exception 'Purchases and inventory modules must be enabled'; end if;
  select id into return_id from public.purchase_returns where business_id=p_business_id and request_key=p_request_key;
  if return_id is not null then return return_id; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text||p_request_key::text,0));
  select id into return_id from public.purchase_returns where business_id=p_business_id and request_key=p_request_key;
  if return_id is not null then return return_id; end if;
  if p_purchase_invoice_id is not null then
    select * into invoice from public.purchase_invoices i where i.business_id=p_business_id and i.id=p_purchase_invoice_id and i.supplier_id=p_supplier_id for update;
    if not found then raise exception 'Supplier invoice does not belong to this supplier'; end if;
  end if;
  select * into supplier from public.suppliers s where s.business_id=p_business_id and s.id=p_supplier_id for update;
  if not found then raise exception 'Supplier not found'; end if;
  if p_items is null or jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Return items must be an array'; end if;
  if jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>100 then raise exception 'Select goods to return'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as x(value) group by (value->>'receipt_item_id')::uuid having count(*)>1) then raise exception 'Each received item may appear once per return'; end if;
  for item in select value from jsonb_array_elements(p_items) order by value->>'receipt_item_id' loop
    select ri.* into receipt_item from public.purchase_receipt_items ri join public.purchase_receipts r on r.business_id=ri.business_id and r.id=ri.receipt_id
    where ri.business_id=p_business_id and ri.id=(item->>'receipt_item_id')::uuid and r.supplier_id=p_supplier_id and (p_purchase_invoice_id is null or r.purchase_invoice_id=p_purchase_invoice_id) for update of ri;
    if not found then raise exception 'Return item is not an eligible receipt for this supplier'; end if;
    qty:=(item->>'quantity')::numeric;if qty is null or qty<=0 or qty<>round(qty,3) then raise exception 'Return quantity is invalid'; end if;
    select coalesce(sum(pri.quantity),0) into remaining from public.purchase_return_items pri where pri.business_id=p_business_id and pri.receipt_item_id=receipt_item.id;
    remaining:=receipt_item.quantity-remaining;if qty>remaining then raise exception 'Return exceeds received quantity not already returned'; end if;
    select p.id into product from public.products p where p.business_id=p_business_id and p.id=receipt_item.product_id for update;
    if not found then raise exception 'Product not found'; end if;
    select coalesce(sum(sm.quantity_delta),0) into actual_stock from public.stock_movements sm where sm.business_id=p_business_id and sm.product_id=receipt_item.product_id and sm.batch_id is not distinct from receipt_item.batch_id;
    if qty+coalesce((select sum((x.value->>'quantity')::numeric) from jsonb_array_elements(ret_lines) as x(value) where x.value->>'product_id'=receipt_item.product_id::text and nullif(x.value->>'batch_id','')::uuid is not distinct from receipt_item.batch_id),0)>actual_stock then raise exception 'Not enough stock remains to return this quantity'; end if;
    if receipt_item.purchase_invoice_item_id is not null then
      if exists(select 1 from jsonb_array_elements(ret_lines) as x(value) where x.value->>'purchase_invoice_item_id'=receipt_item.purchase_invoice_item_id::text) then raise exception 'Return invoice item quantities separately'; end if;
      select * into invoice_line from public.purchase_invoice_items ii where ii.business_id=p_business_id and ii.id=receipt_item.purchase_invoice_item_id;
      select coalesce(sum(ri.quantity),0) into invoice_received_qty from public.purchase_receipt_items ri where ri.business_id=p_business_id and ri.purchase_invoice_item_id=invoice_line.id;
      select coalesce(sum(pri.quantity),0),coalesce(sum(pri.line_total),0) into invoice_returned_qty,invoice_returned_value
        from public.purchase_return_items pri join public.purchase_receipt_items ri on ri.business_id=pri.business_id and ri.id=pri.receipt_item_id
        where pri.business_id=p_business_id and ri.purchase_invoice_item_id=invoice_line.id;
      if qty>invoice_received_qty-invoice_returned_qty then raise exception 'Return quantity exceeds the invoice goods already received'; end if;
      if qty=invoice_received_qty-invoice_returned_qty then value:=round(invoice_line.line_total*invoice_received_qty/invoice_line.invoiced_quantity,2)-invoice_returned_value;
      else value:=round(invoice_line.line_total*qty/invoice_line.invoiced_quantity,2); end if;
    else value:=round(qty*receipt_item.unit_cost,2); end if;
    total_value:=total_value+value;
    ret_lines:=ret_lines||jsonb_build_array(jsonb_build_object('receipt_item_id',receipt_item.id,'product_id',receipt_item.product_id,'product_name',receipt_item.product_name,'batch_id',receipt_item.batch_id,'quantity',qty,'unit_cost',receipt_item.unit_cost,'line_total',value,'reason',left(trim(coalesce(item->>'reason',p_reason)),500)));
    if invoice.id is not null and receipt_item.purchase_invoice_item_id is not null then rolled_invoice:=true;end if;
  end loop;
  return_number:='PR-'||to_char(now(),'YYYY')||'-'||lpad(nextval('public.purchase_return_number_seq')::text,9,'0');return_id:=gen_random_uuid();
  insert into public.purchase_returns(id,business_id,supplier_id,purchase_invoice_id,request_key,return_number,supplier_name,supplier_credit_reference,settlement_type,total_amount,reason,created_by)
  values(return_id,p_business_id,p_supplier_id,p_purchase_invoice_id,p_request_key,return_number,supplier.name,nullif(trim(p_credit_reference),''),p_settlement_type,total_value,trim(p_reason),(select auth.uid()));
  insert into public.warehouses(business_id,name) values(p_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse_id;
  for item in select value from jsonb_array_elements(ret_lines) loop
    insert into public.purchase_return_items(business_id,return_id,receipt_item_id,product_id,product_name,batch_id,quantity,unit_cost,line_total,reason)
    values(p_business_id,return_id,(item->>'receipt_item_id')::uuid,(item->>'product_id')::uuid,item->>'product_name',nullif(item->>'batch_id','')::uuid,(item->>'quantity')::numeric,(item->>'unit_cost')::numeric,(item->>'line_total')::numeric,item->>'reason') returning id into line_id;
    insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key)
    values(p_business_id,(item->>'product_id')::uuid,warehouse_id,nullif(item->>'batch_id','')::uuid,-(item->>'quantity')::numeric,(item->>'unit_cost')::numeric,'return','Supplier return '||return_number,(select auth.uid()),line_id);
  end loop;
  if p_purchase_invoice_id is not null and rolled_invoice then
    update public.purchase_invoices set returned_amount=returned_amount+total_value,status=case when returned_amount+total_value>=total then 'returned' else 'partially_returned' end where business_id=p_business_id and id=p_purchase_invoice_id;
  end if;
  perform public.post_supplier_ledger_entry(p_business_id,p_supplier_id,'purchase_return',return_id,'purchase_return',-total_value,coalesce(nullif(trim(p_credit_reference),''),return_number),case when p_settlement_type='refund' then 'Supplier refund for return '||return_number else 'Supplier credit for return '||return_number end);
  return return_id;
end $$;
revoke all on function public.return_supplier_goods(uuid,uuid,uuid,uuid,jsonb,text,text,text) from public;
grant execute on function public.return_supplier_goods(uuid,uuid,uuid,uuid,jsonb,text,text,text) to authenticated;

notify pgrst,'reload schema';
