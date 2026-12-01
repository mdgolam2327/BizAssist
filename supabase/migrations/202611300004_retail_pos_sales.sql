-- Retail POS, customers, configurable tax, payment history, loyalty and returns.
create sequence public.retail_invoice_number_seq as bigint;

insert into public.industry_modules(id,name,description,category)
values('point_of_sale','Point of sale','Retail checkout, customer payments, invoices and returns.','optional')
on conflict(id) do update set name=excluded.name,description=excluded.description,category=excluded.category;
insert into public.industry_module_types(business_type_id,module_id)
select id,'point_of_sale' from public.business_types where active on conflict do nothing;
insert into public.business_modules(business_id,module_id,enabled,enabled_by)
select id,'point_of_sale',billing_enabled and inventory_enabled,created_by from public.businesses on conflict(business_id,module_id) do nothing;

create or replace function public.enforce_point_of_sale_prerequisites()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.module_id='point_of_sale' and new.enabled and not exists(
    select 1 from public.businesses b where b.id=new.business_id and b.billing_enabled and b.inventory_enabled and b.archived_at is null
  ) then new.enabled:=false; end if;
  return new;
end $$;
create trigger business_modules_point_of_sale_prerequisites
before insert or update of enabled on public.business_modules
for each row execute function public.enforce_point_of_sale_prerequisites();

create table public.customers (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null check(char_length(trim(name)) between 1 and 160), phone text, email text, address text,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(), archived_at timestamptz,
  unique(business_id,id)
);
create index customers_business_name_idx on public.customers(business_id,lower(name)) where archived_at is null;
create index customers_business_phone_idx on public.customers(business_id,phone) where phone is not null and archived_at is null;

create table public.business_pos_settings (
  business_id uuid primary key references public.businesses(id) on delete cascade,
  max_discount_percent numeric(5,2) not null default 0 check(max_discount_percent between 0 and 100),
  discount_roles text[] not null default array['owner','manager']::text[],
  loyalty_earn_per_currency numeric(8,4) not null default 0 check(loyalty_earn_per_currency between 0 and 1000),
  loyalty_currency_per_point numeric(10,4) not null default 0 check(loyalty_currency_per_point between 0 and 1000),
  loyalty_redeem_roles text[] not null default array['owner','manager','sales']::text[],
  updated_at timestamptz not null default now()
);
create table public.business_tax_rates (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null check(char_length(trim(name)) between 1 and 80), rate_percent numeric(7,4) not null check(rate_percent between 0 and 100),
  active boolean not null default true, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,name)
);
create index business_tax_rates_active_idx on public.business_tax_rates(business_id,name) where active;

create table public.sales (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id),
  invoice_number text not null unique, request_key uuid not null, customer_id uuid,
  seller_name text not null, seller_owner_name text, seller_phone text, seller_address text, seller_gstin text,
  customer_name text not null default 'Walk-in customer', customer_phone text, customer_email text, customer_address text,
  created_by uuid not null references auth.users(id),
  status text not null default 'due' check(status in ('due','partially_paid','paid','partially_refunded','refunded')),
  subtotal numeric(14,2) not null check(subtotal>=0), item_discount_total numeric(14,2) not null default 0 check(item_discount_total>=0),
  invoice_discount_type text not null default 'none' check(invoice_discount_type in ('none','percent','fixed')),
  invoice_discount_value numeric(14,2) not null default 0 check(invoice_discount_value>=0), invoice_discount_amount numeric(14,2) not null default 0 check(invoice_discount_amount>=0),
  loyalty_points_redeemed integer not null default 0 check(loyalty_points_redeemed>=0), loyalty_discount_amount numeric(14,2) not null default 0 check(loyalty_discount_amount>=0),
  discount_total numeric(14,2) not null default 0 check(discount_total>=0), tax_total numeric(14,2) not null default 0 check(tax_total>=0),
  total numeric(14,2) not null check(total>=0), paid_amount numeric(14,2) not null default 0 check(paid_amount>=0),
  refunded_amount numeric(14,2) not null default 0 check(refunded_amount>=0), returned_total numeric(14,2) not null default 0 check(returned_total>=0),
  loyalty_points_earned integer not null default 0 check(loyalty_points_earned>=0), loyalty_points_earned_reversed integer not null default 0 check(loyalty_points_earned_reversed>=0),
  loyalty_points_restored integer not null default 0 check(loyalty_points_restored>=0), currency char(3) not null, created_at timestamptz not null default now(),
  due_amount numeric(14,2) generated always as (greatest(total-returned_total-(paid_amount-refunded_amount),0)) stored,
  unique(business_id,id), unique(business_id,request_key),
  foreign key(business_id,customer_id) references public.customers(business_id,id)
);
create index sales_business_created_idx on public.sales(business_id,created_at desc);
create index sales_business_customer_idx on public.sales(business_id,customer_id,created_at desc);
create index sales_business_invoice_idx on public.sales(business_id,invoice_number);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, sale_id uuid not null, product_id uuid not null, batch_id uuid,
  product_name text not null, product_sku text not null, product_barcode text, product_image_path text, unit text not null,
  quantity numeric(14,3) not null check(quantity>0), unit_price numeric(14,2) not null check(unit_price>=0), gross_amount numeric(14,2) not null check(gross_amount>=0),
  discount_type text not null default 'none' check(discount_type in ('none','percent','fixed')), discount_value numeric(14,2) not null default 0 check(discount_value>=0),
  discount_amount numeric(14,2) not null default 0 check(discount_amount>=0), invoice_discount_amount numeric(14,2) not null default 0 check(invoice_discount_amount>=0),
  tax_details jsonb not null default '[]'::jsonb check(jsonb_typeof(tax_details)='array'), tax_amount numeric(14,2) not null default 0 check(tax_amount>=0),
  line_total numeric(14,2) not null check(line_total>=0), returned_quantity numeric(14,3) not null default 0 check(returned_quantity>=0), created_at timestamptz not null default now(),
  unique(business_id,id), foreign key(business_id,sale_id) references public.sales(business_id,id),
  foreign key(business_id,product_id) references public.products(business_id,id),
  foreign key(business_id,product_id,batch_id) references public.product_batches(business_id,product_id,id)
);
create index sale_items_sale_idx on public.sale_items(business_id,sale_id);

create table public.sale_payments (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, sale_id uuid not null, request_key uuid not null,
  method text not null check(method in ('cash','card','upi','bank_transfer','other')), method_label text,
  amount numeric(14,2) not null check(amount>0), reference text, created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  foreign key(business_id,sale_id) references public.sales(business_id,id), unique(business_id,request_key)
);
create index sale_payments_sale_idx on public.sale_payments(business_id,sale_id,created_at);

create table public.sale_returns (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, sale_id uuid not null, request_key uuid not null,
  reason text not null, returned_total numeric(14,2) not null check(returned_total>=0), refund_amount numeric(14,2) not null default 0 check(refund_amount>=0),
  created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  foreign key(business_id,sale_id) references public.sales(business_id,id), unique(business_id,request_key)
);
create index sale_returns_sale_idx on public.sale_returns(business_id,sale_id,created_at desc);
create table public.sale_return_items (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, return_id uuid not null references public.sale_returns(id), sale_item_id uuid not null,
  quantity numeric(14,3) not null check(quantity>0), restocked boolean not null, reason text not null, returned_value numeric(14,2) not null check(returned_value>=0),
  created_at timestamptz not null default now(), foreign key(business_id,sale_item_id) references public.sale_items(business_id,id)
);
create table public.sale_refunds (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, return_id uuid not null references public.sale_returns(id),
  request_key uuid not null, method text not null check(method in ('cash','card','upi','bank_transfer','other')), method_label text,
  amount numeric(14,2) not null check(amount>0), reference text, created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  unique(business_id,request_key)
);

create table public.customer_loyalty_ledger (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, customer_id uuid not null,
  source_type text not null check(source_type in ('sale','sale_return','adjustment')), source_id uuid not null,
  entry_type text not null check(entry_type in ('earned','redeemed','earned_reversed','redeemed_restored','adjustment')),
  points_delta integer not null check(points_delta<>0), note text, created_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  foreign key(business_id,customer_id) references public.customers(business_id,id), unique(business_id,source_type,source_id,entry_type)
);
create index customer_loyalty_ledger_customer_idx on public.customer_loyalty_ledger(business_id,customer_id,created_at desc);
create view public.customer_loyalty_balances with (security_invoker=true) as
select c.business_id,c.id as customer_id,coalesce(sum(l.points_delta),0)::bigint as points_balance
from public.customers c left join public.customer_loyalty_ledger l on l.business_id=c.business_id and l.customer_id=c.id
where c.archived_at is null group by c.business_id,c.id;

create or replace function public.get_business_customer_summary(p_business_id uuid,p_customer_id uuid)
returns table(purchase_total numeric,outstanding_due numeric,points_balance bigint)
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.is_business_member(p_business_id) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.customers c where c.business_id=p_business_id and c.id=p_customer_id and c.archived_at is null) then raise exception 'Customer not found'; end if;
  return query select coalesce(sum(s.total-s.returned_total),0)::numeric(14,2),coalesce(sum(s.due_amount),0)::numeric(14,2),
    coalesce((select sum(l.points_delta)::bigint from public.customer_loyalty_ledger l where l.business_id=p_business_id and l.customer_id=p_customer_id),0)::bigint
    from public.sales s where s.business_id=p_business_id and s.customer_id=p_customer_id;
end $$;
revoke all on function public.get_business_customer_summary(uuid,uuid) from public;
grant execute on function public.get_business_customer_summary(uuid,uuid) to authenticated;

alter table public.customers enable row level security;
alter table public.business_pos_settings enable row level security;
alter table public.business_tax_rates enable row level security;
alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.sale_payments enable row level security;
alter table public.sale_returns enable row level security;
alter table public.sale_return_items enable row level security;
alter table public.sale_refunds enable row level security;
alter table public.customer_loyalty_ledger enable row level security;
create policy "members read POS customers" on public.customers for select to authenticated using(public.is_business_member(business_id));
create policy "members read POS settings" on public.business_pos_settings for select to authenticated using(public.is_business_member(business_id));
create policy "members read business tax rates" on public.business_tax_rates for select to authenticated using(public.is_business_member(business_id));
create policy "members read sales" on public.sales for select to authenticated using(public.is_business_member(business_id));
create policy "members read sale items" on public.sale_items for select to authenticated using(public.is_business_member(business_id));
create policy "members read sale payments" on public.sale_payments for select to authenticated using(public.is_business_member(business_id));
create policy "members read sale returns" on public.sale_returns for select to authenticated using(public.is_business_member(business_id));
create policy "members read sale return items" on public.sale_return_items for select to authenticated using(public.is_business_member(business_id));
create policy "members read sale refunds" on public.sale_refunds for select to authenticated using(public.is_business_member(business_id));
create policy "members read customer loyalty ledger" on public.customer_loyalty_ledger for select to authenticated using(public.is_business_member(business_id));
grant select on public.customers,public.business_pos_settings,public.business_tax_rates,public.sales,public.sale_items,public.sale_payments,public.sale_returns,public.sale_return_items,public.sale_refunds,public.customer_loyalty_ledger,public.customer_loyalty_balances to authenticated;

create or replace function public.save_business_pos_settings(p_business_id uuid,p_max_discount_percent numeric,p_discount_roles text[],p_earn_per_currency numeric,p_currency_per_point numeric,p_redeem_roles text[])
returns void language plpgsql security definer set search_path='' as $$
begin
  if not public.has_business_role(p_business_id,array['owner','manager']) then raise exception 'Not authorized'; end if;
  if p_max_discount_percent not between 0 and 100 or p_earn_per_currency not between 0 and 1000 or p_currency_per_point not between 0 and 1000 then raise exception 'Invalid POS settings'; end if;
  if exists(select 1 from unnest(coalesce(p_discount_roles,'{}'::text[])||coalesce(p_redeem_roles,'{}'::text[])) r where r not in ('owner','manager','accountant','sales','inventory','delivery')) then raise exception 'Invalid role'; end if;
  insert into public.business_pos_settings(business_id,max_discount_percent,discount_roles,loyalty_earn_per_currency,loyalty_currency_per_point,loyalty_redeem_roles)
  values(p_business_id,p_max_discount_percent,coalesce(p_discount_roles,'{}'),p_earn_per_currency,p_currency_per_point,coalesce(p_redeem_roles,'{}'))
  on conflict(business_id) do update set max_discount_percent=excluded.max_discount_percent,discount_roles=excluded.discount_roles,loyalty_earn_per_currency=excluded.loyalty_earn_per_currency,loyalty_currency_per_point=excluded.loyalty_currency_per_point,loyalty_redeem_roles=excluded.loyalty_redeem_roles,updated_at=now();
end $$;
revoke all on function public.save_business_pos_settings(uuid,numeric,text[],numeric,numeric,text[]) from public;
grant execute on function public.save_business_pos_settings(uuid,numeric,text[],numeric,numeric,text[]) to authenticated;

create or replace function public.save_business_tax_rate(p_business_id uuid,p_rate_id uuid,p_name text,p_rate_percent numeric,p_active boolean)
returns uuid language plpgsql security definer set search_path='' as $$
declare result_id uuid;
begin
  if not public.has_business_role(p_business_id,array['owner','manager']) then raise exception 'Not authorized'; end if;
  if length(trim(coalesce(p_name,''))) not between 1 and 80 or p_rate_percent not between 0 and 100 then raise exception 'Invalid tax rate'; end if;
  if p_rate_id is null then
    insert into public.business_tax_rates(business_id,name,rate_percent,active) values(p_business_id,trim(p_name),p_rate_percent,coalesce(p_active,true)) returning id into result_id;
  else
    update public.business_tax_rates set name=trim(p_name),rate_percent=p_rate_percent,active=coalesce(p_active,false),updated_at=now() where business_id=p_business_id and id=p_rate_id returning id into result_id;
    if result_id is null then raise exception 'Tax rate not found'; end if;
  end if;
  return result_id;
end $$;
revoke all on function public.save_business_tax_rate(uuid,uuid,text,numeric,boolean) from public;
grant execute on function public.save_business_tax_rate(uuid,uuid,text,numeric,boolean) to authenticated;

create or replace function public.create_business_customer(p_business_id uuid,p_name text,p_phone text,p_email text,p_address text)
returns uuid language plpgsql security definer set search_path='' as $$
declare customer_id uuid;
begin
  if not public.has_business_role(p_business_id,array['owner','manager','sales']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='customers' and enabled) then raise exception 'Customers module is disabled'; end if;
  if length(trim(coalesce(p_name,''))) not between 1 and 160 or length(coalesce(p_phone,''))>32 or length(coalesce(p_email,''))>254 or length(coalesce(p_address,''))>500
    or (nullif(trim(p_email),'') is not null and p_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$') then raise exception 'Invalid customer details'; end if;
  insert into public.customers(business_id,name,phone,email,address) values(p_business_id,trim(p_name),nullif(trim(p_phone),''),nullif(lower(trim(p_email)),''),nullif(trim(p_address),'')) returning id into customer_id;
  return customer_id;
end $$;
revoke all on function public.create_business_customer(uuid,text,text,text,text) from public;
grant execute on function public.create_business_customer(uuid,text,text,text,text) to authenticated;

create or replace function public.get_pos_sellable_inventory(p_business_id uuid)
returns table(product_id uuid,name text,sku text,barcode text,image_path text,unit text,selling_price numeric,on_hand numeric,batch_id uuid,batch_number text,expiry_date date,attributes jsonb)
language plpgsql stable security definer set search_path='' as $$
begin
  if not public.has_business_role(p_business_id,array['owner','manager','sales','inventory']) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='point_of_sale' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'POS inventory is disabled'; end if;
  return query
  with batched as (
    select pb.business_id,pb.product_id,pb.id,pb.batch_number,pb.expiry_date,sum(sm.quantity_delta)::numeric(14,3) quantity
    from public.product_batches pb join public.stock_movements sm on sm.business_id=pb.business_id and sm.product_id=pb.product_id and sm.batch_id=pb.id
    where pb.business_id=p_business_id group by pb.business_id,pb.product_id,pb.id,pb.batch_number,pb.expiry_date having sum(sm.quantity_delta)>0
  ), unbatched as (
    select sm.business_id,sm.product_id,sum(sm.quantity_delta)::numeric(14,3) quantity
    from public.stock_movements sm where sm.business_id=p_business_id and sm.batch_id is null group by sm.business_id,sm.product_id having sum(sm.quantity_delta)>0
  )
  select p.id,p.name,p.sku,p.barcode,p.image_path,p.unit,p.selling_price,b.quantity,b.id,b.batch_number,b.expiry_date,p.attributes
  from batched b join public.products p on p.business_id=b.business_id and p.id=b.product_id where p.active and p.archived_at is null and (b.expiry_date is null or b.expiry_date>=current_date)
  union all
  select p.id,p.name,p.sku,p.barcode,p.image_path,p.unit,p.selling_price,u.quantity,null::uuid,null::text,null::date,p.attributes
  from unbatched u join public.products p on p.business_id=u.business_id and p.id=u.product_id where p.active and p.archived_at is null
  order by 2,11 nulls last;
end $$;
revoke all on function public.get_pos_sellable_inventory(uuid) from public;
grant execute on function public.get_pos_sellable_inventory(uuid) to authenticated;

create or replace function public.checkout_business_sale(
  p_business_id uuid,p_request_key uuid,p_customer_id uuid,p_new_customer jsonb,p_lines jsonb,
  p_invoice_discount_type text,p_invoice_discount_value numeric,p_tax_rate_ids uuid[],p_redeem_points integer,p_payments jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare
  caller_role text; sale_id uuid; customer_id uuid; customer public.customers; business public.businesses; settings public.business_pos_settings;
  line jsonb; line_item jsonb; product record; batch public.product_batches; item_id uuid; warehouse_id uuid; qty numeric; price numeric; gross numeric; item_discount numeric; line_base numeric;
  subtotal numeric:=0; item_discount_total numeric:=0; post_item_subtotal numeric:=0; invoice_discount numeric:=0; loyalty_discount numeric:=0; discount_total numeric:=0; tax_total numeric:=0; grand_total numeric:=0; paid numeric:=0;
  tax_amount numeric; line_tax numeric; invoice_alloc numeric; loyalty_alloc numeric; invoice_remaining numeric; loyalty_remaining numeric; line_index integer:=0; line_count integer;
  points_balance bigint:=0; points_earn integer:=0; pay jsonb; payment_total numeric:=0; new_invoice text; invoice_sequence bigint; calc_lines jsonb:='[]'::jsonb; tax_details jsonb;
  tax record; amount numeric; final_status text; earn_basis numeric; max_discount numeric;
begin
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','sales') then raise exception 'Not authorized to make sales'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='point_of_sale' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='sales' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='inventory' and enabled)
    or not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='products' and enabled) then raise exception 'POS, sales, products and inventory must be enabled'; end if;
  if p_request_key is null then raise exception 'Checkout request key is required'; end if;
  select id into sale_id from public.sales where business_id=p_business_id and request_key=p_request_key;
  if sale_id is not null then return sale_id; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text||p_request_key::text,0));
  select id into sale_id from public.sales where business_id=p_business_id and request_key=p_request_key;
  if sale_id is not null then return sale_id; end if;
  if p_lines is null or jsonb_typeof(p_lines)<>'array' then raise exception 'Sale items must be an array'; end if;
  if jsonb_array_length(p_lines)<1 or jsonb_array_length(p_lines)>100 then raise exception 'Add one to 100 sale items'; end if;
  if p_payments is null or jsonb_typeof(p_payments)<>'array' then raise exception 'Payments must be an array'; end if;
  if jsonb_array_length(p_payments)>10 then raise exception 'Too many payment entries'; end if;
  if p_invoice_discount_type is null or p_invoice_discount_type not in ('none','percent','fixed') or p_invoice_discount_value is null or p_invoice_discount_value<0 then raise exception 'Invalid invoice discount'; end if;
  if p_redeem_points is null or p_redeem_points<0 then raise exception 'Invalid loyalty points'; end if;
  if exists(select 1 from jsonb_array_elements(p_lines) as x(value) group by (value->>'product_id')::uuid,coalesce(nullif(value->>'batch_id','')::uuid,'00000000-0000-0000-0000-000000000000'::uuid) having count(*)>1) then raise exception 'Each product batch may appear once'; end if;
  select * into business from public.businesses b where b.id=p_business_id and b.archived_at is null;
  if not found or not business.billing_enabled then raise exception 'Billing is not enabled'; end if;
  select * into settings from public.business_pos_settings s where s.business_id=p_business_id;
  if not found then
    settings.business_id:=p_business_id;settings.max_discount_percent:=0;settings.discount_roles:=array['owner','manager'];
    settings.loyalty_earn_per_currency:=0;settings.loyalty_currency_per_point:=0;settings.loyalty_redeem_roles:=array['owner','manager','sales'];
  end if;
  if coalesce(cardinality(p_tax_rate_ids),0)>0 and (select count(*) from public.business_tax_rates r where r.business_id=p_business_id and r.active and r.id=any(p_tax_rate_ids))<>cardinality(p_tax_rate_ids) then raise exception 'A selected tax rate is unavailable'; end if;
  if p_invoice_discount_type<>'none' or exists(select 1 from jsonb_array_elements(p_lines) x where coalesce(x->>'discount_type','none')<>'none') then
    if not caller_role=any(settings.discount_roles) then raise exception 'This role cannot apply discounts'; end if;
    if settings.max_discount_percent<=0 then raise exception 'Discounts are not enabled'; end if;
  end if;
  if p_redeem_points>0 and not caller_role=any(settings.loyalty_redeem_roles) then raise exception 'This role cannot redeem loyalty points'; end if;
  if p_redeem_points>0 and settings.loyalty_currency_per_point<=0 then raise exception 'Loyalty redemption is not configured'; end if;
  if p_customer_id is not null then
    if p_new_customer is not null then raise exception 'Choose an existing customer or create a new customer, not both'; end if;
    select * into customer from public.customers c where c.id=p_customer_id and c.business_id=p_business_id and c.archived_at is null for update;
    if not found then raise exception 'Customer is unavailable'; end if;
    customer_id:=customer.id;
  elsif p_new_customer is not null then
    if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='customers' and enabled) then raise exception 'Customers module is disabled'; end if;
    if jsonb_typeof(p_new_customer)<>'object' or length(trim(coalesce(p_new_customer->>'name',''))) not between 1 and 160 or length(coalesce(p_new_customer->>'phone',''))>32 or length(coalesce(p_new_customer->>'email',''))>254 or length(coalesce(p_new_customer->>'address',''))>500
      or (nullif(trim(p_new_customer->>'email'),'') is not null and (p_new_customer->>'email') !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$') then raise exception 'Enter valid customer details'; end if;
    insert into public.customers(business_id,name,phone,email,address)
    values(p_business_id,left(trim(p_new_customer->>'name'),160),nullif(left(trim(coalesce(p_new_customer->>'phone','')),32),''),nullif(lower(left(trim(coalesce(p_new_customer->>'email','')),254)),''),nullif(left(trim(coalesce(p_new_customer->>'address','')),500),'')) returning * into customer;
    customer_id:=customer.id;
  end if;
  if customer_id is not null then select coalesce(sum(l.points_delta),0)::bigint into points_balance from public.customer_loyalty_ledger l where l.business_id=p_business_id and l.customer_id=customer_id; end if;
  if p_redeem_points>points_balance then raise exception 'Customer does not have enough loyalty points'; end if;
  if p_redeem_points>0 then loyalty_discount:=round(p_redeem_points*settings.loyalty_currency_per_point,2); end if;
  select count(*) into line_count from jsonb_array_elements(p_lines);
  for line in select value from jsonb_array_elements(p_lines) order by value->>'product_id',value->>'batch_id' loop
    qty:=(line->>'quantity')::numeric;
    if qty is null or qty<=0 or qty>99999999999.999 or qty<>round(qty,3) then raise exception 'Enter a valid quantity with up to three decimal places'; end if;
    if coalesce(line->>'discount_type','none') not in ('none','percent','fixed') or coalesce((line->>'discount_value')::numeric,0)<0 then raise exception 'Invalid item discount'; end if;
    select p.id,p.name,p.sku,p.barcode,p.image_path,p.unit,p.selling_price,p.attributes into product
    from public.products p where p.business_id=p_business_id and p.id=(line->>'product_id')::uuid and p.active and p.archived_at is null for update;
    if not found then raise exception 'A product is unavailable'; end if;
    batch:=null;
    if business.business_type='pharmacy' and nullif(line->>'batch_id','') is null then raise exception 'Select a medicine batch'; end if;
    if nullif(line->>'batch_id','') is not null then
      select * into batch from public.product_batches b where b.business_id=p_business_id and b.product_id=product.id and b.id=(line->>'batch_id')::uuid;
      if not found then raise exception 'Batch does not belong to this product'; end if;
      if batch.expiry_date is not null and batch.expiry_date<current_date then raise exception 'Expired batches cannot be sold'; end if;
      select coalesce(sum(sm.quantity_delta),0) into amount from public.stock_movements sm where sm.business_id=p_business_id and sm.product_id=product.id and sm.batch_id=batch.id;
    else
      if exists(select 1 from public.stock_movements sm where sm.business_id=p_business_id and sm.product_id=product.id and sm.batch_id is not null group by sm.batch_id having sum(sm.quantity_delta)>0) then raise exception 'Select a batch for this product'; end if;
      select coalesce(sum(sm.quantity_delta),0) into amount from public.stock_movements sm where sm.business_id=p_business_id and sm.product_id=product.id and sm.batch_id is null;
    end if;
    if amount<qty then raise exception 'Insufficient stock for %',product.name; end if;
    price:=product.selling_price;gross:=round(price*qty,2);
    item_discount:=case coalesce(line->>'discount_type','none') when 'percent' then round(gross*coalesce((line->>'discount_value')::numeric,0)/100,2) when 'fixed' then coalesce((line->>'discount_value')::numeric,0) else 0 end;
    if item_discount>gross then raise exception 'Item discount cannot exceed its price'; end if;
    if item_discount>0 and (item_discount/greatest(gross,0.01)*100)>settings.max_discount_percent then raise exception 'Item discount exceeds the configured maximum'; end if;
    subtotal:=subtotal+gross;item_discount_total:=item_discount_total+item_discount;line_base:=gross-item_discount;post_item_subtotal:=post_item_subtotal+line_base;
    calc_lines:=calc_lines||jsonb_build_array(jsonb_build_object('product_id',product.id,'batch_id',batch.id,'name',product.name,'sku',product.sku,'barcode',product.barcode,'image_path',product.image_path,'unit',product.unit,'quantity',qty,'unit_price',price,'gross',gross,'discount_type',coalesce(line->>'discount_type','none'),'discount_value',coalesce((line->>'discount_value')::numeric,0),'discount_amount',item_discount,'base',line_base));
  end loop;
  if p_invoice_discount_type='percent' then invoice_discount:=round(post_item_subtotal*p_invoice_discount_value/100,2);elsif p_invoice_discount_type='fixed' then invoice_discount:=p_invoice_discount_value;end if;
  if invoice_discount>post_item_subtotal then raise exception 'Invoice discount cannot exceed the subtotal'; end if;
  if p_invoice_discount_type='percent' and p_invoice_discount_value>settings.max_discount_percent then raise exception 'Invoice discount exceeds the configured maximum'; end if;
  if invoice_discount>0 and invoice_discount/greatest(post_item_subtotal,0.01)*100>settings.max_discount_percent then raise exception 'Invoice discount exceeds the configured maximum'; end if;
  if invoice_discount+loyalty_discount>post_item_subtotal then raise exception 'Discounts exceed the amount due'; end if;
  discount_total:=item_discount_total+invoice_discount+loyalty_discount;invoice_remaining:=invoice_discount;loyalty_remaining:=loyalty_discount;line_index:=0;
  for line_item in select value from jsonb_array_elements(calc_lines) loop
    line_index:=line_index+1;line_base:=(line_item->>'base')::numeric;
    if post_item_subtotal=0 then invoice_alloc:=0;elsif line_index=line_count then invoice_alloc:=invoice_remaining;else invoice_alloc:=round(invoice_discount*line_base/post_item_subtotal,2);end if;
    invoice_remaining:=invoice_remaining-invoice_alloc;line_base:=line_base-invoice_alloc;
    if post_item_subtotal-invoice_discount=0 then loyalty_alloc:=0;elsif line_index=line_count then loyalty_alloc:=loyalty_remaining;else loyalty_alloc:=round(loyalty_discount*line_base/(post_item_subtotal-invoice_discount),2);end if;
    loyalty_remaining:=loyalty_remaining-loyalty_alloc;line_base:=line_base-loyalty_alloc;line_tax:=0;tax_details:='[]'::jsonb;
    for tax in select r.name,r.rate_percent from public.business_tax_rates r where r.business_id=p_business_id and r.active and r.id=any(coalesce(p_tax_rate_ids,'{}'::uuid[])) order by r.id loop
      tax_amount:=round(line_base*tax.rate_percent/100,2);line_tax:=line_tax+tax_amount;
      tax_details:=tax_details||jsonb_build_array(jsonb_build_object('name',tax.name,'rate_percent',tax.rate_percent,'amount',tax_amount));
    end loop;
    tax_total:=tax_total+line_tax;grand_total:=grand_total+line_base+line_tax;
    calc_lines:=jsonb_set(calc_lines,array[(line_index-1)::text],line_item||jsonb_build_object('invoice_discount_amount',invoice_alloc,'tax_details',tax_details,'tax_amount',line_tax,'line_total',line_base+line_tax));
  end loop;
  for pay in select value from jsonb_array_elements(p_payments) loop
    if pay->>'method' not in ('cash','card','upi','bank_transfer','other') then raise exception 'Unsupported payment method'; end if;
    amount:=(pay->>'amount')::numeric;
    if amount is null or amount<=0 or amount<>round(amount,2) then raise exception 'Payment amounts must be positive and use cents'; end if;
    if pay->>'method'='other' and length(trim(coalesce(pay->>'method_label','')))=0 then raise exception 'Name the other payment method'; end if;
    payment_total:=payment_total+amount;
  end loop;
  if payment_total>grand_total then raise exception 'Payments cannot exceed the invoice total'; end if;
  paid:=payment_total;invoice_sequence:=nextval('public.retail_invoice_number_seq');new_invoice:='BA-'||to_char(now(),'YYYY')||'-'||lpad(invoice_sequence::text,9,'0');
  if paid>=grand_total then final_status:='paid';elsif paid>0 then final_status:='partially_paid';else final_status:='due';end if;
  points_earn:=case when customer_id is not null then floor(greatest(subtotal-discount_total,0)*settings.loyalty_earn_per_currency)::integer else 0 end;
  insert into public.sales(business_id,invoice_number,request_key,customer_id,seller_name,seller_owner_name,seller_phone,seller_address,seller_gstin,customer_name,customer_phone,customer_email,customer_address,created_by,status,subtotal,item_discount_total,invoice_discount_type,invoice_discount_value,invoice_discount_amount,loyalty_points_redeemed,loyalty_discount_amount,discount_total,tax_total,total,paid_amount,loyalty_points_earned,currency)
  values(p_business_id,new_invoice,p_request_key,customer_id,business.name,business.owner_name,business.phone,business.address,business.gstin,coalesce(customer.name,'Walk-in customer'),customer.phone,customer.email,customer.address,(select auth.uid()),final_status,subtotal,item_discount_total,p_invoice_discount_type,p_invoice_discount_value,invoice_discount,p_redeem_points,loyalty_discount,discount_total,tax_total,grand_total,paid,points_earn,business.currency) returning id into sale_id;
  insert into public.warehouses(business_id,name) values(p_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse_id;
  for line_item in select value from jsonb_array_elements(calc_lines) loop
    insert into public.sale_items(business_id,sale_id,product_id,batch_id,product_name,product_sku,product_barcode,product_image_path,unit,quantity,unit_price,gross_amount,discount_type,discount_value,discount_amount,invoice_discount_amount,tax_details,tax_amount,line_total)
    values(p_business_id,sale_id,(line_item->>'product_id')::uuid,nullif(line_item->>'batch_id','')::uuid,line_item->>'name',line_item->>'sku',line_item->>'barcode',line_item->>'image_path',line_item->>'unit',(line_item->>'quantity')::numeric,(line_item->>'unit_price')::numeric,(line_item->>'gross')::numeric,line_item->>'discount_type',(line_item->>'discount_value')::numeric,(line_item->>'discount_amount')::numeric,(line_item->>'invoice_discount_amount')::numeric,line_item->'tax_details',(line_item->>'tax_amount')::numeric,(line_item->>'line_total')::numeric) returning id into item_id;
    insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key)
    values(p_business_id,(line_item->>'product_id')::uuid,warehouse_id,nullif(line_item->>'batch_id','')::uuid,-(line_item->>'quantity')::numeric,(line_item->>'unit_price')::numeric,'sale','Retail invoice '||new_invoice,(select auth.uid()),item_id);
  end loop;
  for pay in select value from jsonb_array_elements(p_payments) loop
    insert into public.sale_payments(business_id,sale_id,request_key,method,method_label,amount,reference,created_by)
    values(p_business_id,sale_id,gen_random_uuid(),pay->>'method',nullif(trim(pay->>'method_label'),''),(pay->>'amount')::numeric,nullif(trim(pay->>'reference'),''),(select auth.uid()));
  end loop;
  if customer_id is not null and p_redeem_points>0 then insert into public.customer_loyalty_ledger(business_id,customer_id,source_type,source_id,entry_type,points_delta,note,created_by) values(p_business_id,customer_id,'sale',sale_id,'redeemed',-p_redeem_points,'Redeemed on invoice '||new_invoice,(select auth.uid())); end if;
  if customer_id is not null and points_earn>0 then insert into public.customer_loyalty_ledger(business_id,customer_id,source_type,source_id,entry_type,points_delta,note,created_by) values(p_business_id,customer_id,'sale',sale_id,'earned',points_earn,'Earned on invoice '||new_invoice,(select auth.uid())); end if;
  return sale_id;
end $$;
revoke all on function public.checkout_business_sale(uuid,uuid,uuid,jsonb,jsonb,text,numeric,uuid[],integer,jsonb) from public;
grant execute on function public.checkout_business_sale(uuid,uuid,uuid,jsonb,jsonb,text,numeric,uuid[],integer,jsonb) to authenticated;

create or replace function public.record_sale_payment(p_business_id uuid,p_sale_id uuid,p_request_key uuid,p_method text,p_method_label text,p_amount numeric,p_reference text)
returns void language plpgsql security definer set search_path='' as $$
declare s public.sales; caller_role text;
begin
  select * into s from public.sales where business_id=p_business_id and id=p_sale_id for update;
  if not found then raise exception 'Invoice not found'; end if;
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','sales') then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='sales' and enabled) then raise exception 'Sales module is disabled'; end if;
  if p_request_key is null then raise exception 'Payment request key is required'; end if;
  if exists(select 1 from public.sale_payments where business_id=p_business_id and request_key=p_request_key) then return; end if;
  if p_method not in ('cash','card','upi','bank_transfer','other') or p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'Invalid payment'; end if;
  if p_method='other' and length(trim(coalesce(p_method_label,'')))=0 then raise exception 'Name the other payment method'; end if;
  if p_amount>s.total-s.returned_total-(s.paid_amount-s.refunded_amount) then raise exception 'Payment exceeds the outstanding balance'; end if;
  insert into public.sale_payments(business_id,sale_id,request_key,method,method_label,amount,reference,created_by)
  values(p_business_id,p_sale_id,p_request_key,p_method,nullif(trim(p_method_label),''),p_amount,nullif(trim(p_reference),''),(select auth.uid()));
  update public.sales set paid_amount=paid_amount+p_amount,status=case when returned_total>0 then 'partially_refunded' when paid_amount+p_amount>=total then 'paid' else 'partially_paid' end where id=p_sale_id;
end $$;
revoke all on function public.record_sale_payment(uuid,uuid,uuid,text,text,numeric,text) from public;
grant execute on function public.record_sale_payment(uuid,uuid,uuid,text,text,numeric,text) to authenticated;

create or replace function public.return_business_sale(p_business_id uuid,p_sale_id uuid,p_request_key uuid,p_items jsonb,p_refund_method text,p_refund_method_label text,p_refund_reference text)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  s public.sales; caller_role text; x jsonb; si public.sale_items; return_id uuid; ret_lines jsonb:='[]'::jsonb; qty numeric; remaining numeric; returned_value numeric;
  ret_total numeric:=0; refund_amount numeric; warehouse_id uuid; cumulative numeric; points_balance bigint:=0; earned_target integer; earned_reverse integer:=0;
  redeemed_target integer; redeemed_restore integer:=0; already_returned numeric; refund_method text; refund_label text;
begin
  select * into s from public.sales where business_id=p_business_id and id=p_sale_id for update;
  if not found then raise exception 'Invoice not found'; end if;
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','sales') then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='sales' and enabled) then raise exception 'Sales module is disabled'; end if;
  if p_request_key is null then raise exception 'Return request key is required'; end if;
  select id into return_id from public.sale_returns where business_id=p_business_id and request_key=p_request_key;
  if return_id is not null then return return_id; end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'Return items must be an array'; end if;
  if jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>100 then raise exception 'Select return items'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) as j(value) group by (value->>'sale_item_id')::uuid having count(*)>1) then raise exception 'A sale item may only appear once per return'; end if;
  for x in select value from jsonb_array_elements(p_items) loop
    select * into si from public.sale_items i where i.business_id=p_business_id and i.sale_id=p_sale_id and i.id=(x->>'sale_item_id')::uuid for update;
    if not found then raise exception 'Sale item does not belong to this invoice'; end if;
    qty:=(x->>'quantity')::numeric;
    if qty is null or qty<=0 or qty<>round(qty,3) then raise exception 'Return quantity is invalid'; end if;
    remaining:=si.quantity-si.returned_quantity;
    if qty>remaining then raise exception 'Return exceeds the unreturned quantity'; end if;
    if length(trim(coalesce(x->>'reason','')))<2 then raise exception 'Enter a return reason'; end if;
    select coalesce(sum(ri.returned_value),0) into already_returned from public.sale_return_items ri where ri.business_id=p_business_id and ri.sale_item_id=si.id;
    returned_value:=case when qty=remaining then si.line_total-already_returned else round(si.line_total*qty/si.quantity,2) end;
    ret_total:=ret_total+returned_value;
    ret_lines:=ret_lines||jsonb_build_array(jsonb_build_object('sale_item_id',si.id,'product_id',si.product_id,'batch_id',si.batch_id,'quantity',qty,'restocked',coalesce((x->>'restock')::boolean,false),'reason',left(trim(x->>'reason'),500),'returned_value',returned_value));
  end loop;
  refund_amount:=least(ret_total,greatest(s.paid_amount-s.refunded_amount,0));
  if refund_amount>0 and p_refund_method not in ('cash','card','upi','bank_transfer','other') then raise exception 'Select a refund method'; end if;
  if refund_amount>0 and p_refund_method='other' and length(trim(coalesce(p_refund_method_label,'')))=0 then raise exception 'Name the refund method'; end if;
  return_id:=gen_random_uuid();refund_method:=case when refund_amount>0 then p_refund_method end;refund_label:=case when p_refund_method='other' then nullif(trim(p_refund_method_label),'') end;
  insert into public.sale_returns(id,business_id,sale_id,request_key,reason,returned_total,refund_amount,created_by)
  values(return_id,p_business_id,p_sale_id,p_request_key,'Sale return',ret_total,refund_amount,(select auth.uid()));
  insert into public.warehouses(business_id,name) values(p_business_id,'Main warehouse') on conflict(business_id,name) do update set name=excluded.name returning id into warehouse_id;
  for x in select value from jsonb_array_elements(ret_lines) loop
    insert into public.sale_return_items(business_id,return_id,sale_item_id,quantity,restocked,reason,returned_value)
    values(p_business_id,return_id,(x->>'sale_item_id')::uuid,(x->>'quantity')::numeric,(x->>'restocked')::boolean,x->>'reason',(x->>'returned_value')::numeric);
    update public.sale_items set returned_quantity=returned_quantity+(x->>'quantity')::numeric where id=(x->>'sale_item_id')::uuid;
    if (x->>'restocked')::boolean then
      insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,reason,note,created_by,idempotency_key)
      values(p_business_id,(x->>'product_id')::uuid,warehouse_id,nullif(x->>'batch_id','')::uuid,(x->>'quantity')::numeric,'return','Customer return for invoice '||s.invoice_number,(select auth.uid()),gen_random_uuid());
    end if;
  end loop;
  if refund_amount>0 then
    insert into public.sale_refunds(business_id,return_id,request_key,method,method_label,amount,reference,created_by)
    values(p_business_id,return_id,gen_random_uuid(),refund_method,refund_label,refund_amount,nullif(trim(p_refund_reference),''),(select auth.uid()));
  end if;
  if s.customer_id is not null then
    perform 1 from public.customers c where c.business_id=p_business_id and c.id=s.customer_id for update;
    select coalesce(sum(l.points_delta),0)::bigint into points_balance from public.customer_loyalty_ledger l where l.business_id=p_business_id and l.customer_id=s.customer_id;
    cumulative:=s.returned_total+ret_total;
    earned_target:=case when s.total=0 or cumulative>=s.total then s.loyalty_points_earned else floor(s.loyalty_points_earned*cumulative/s.total)::integer end;
    earned_reverse:=least(greatest(earned_target-s.loyalty_points_earned_reversed,0)::bigint,greatest(points_balance,0))::integer;
    redeemed_target:=case when s.total=0 or cumulative>=s.total then s.loyalty_points_redeemed else floor(s.loyalty_points_redeemed*cumulative/s.total)::integer end;
    redeemed_restore:=greatest(redeemed_target-s.loyalty_points_restored,0);
    if earned_reverse>0 then insert into public.customer_loyalty_ledger(business_id,customer_id,source_type,source_id,entry_type,points_delta,note,created_by) values(p_business_id,s.customer_id,'sale_return',return_id,'earned_reversed',-earned_reverse,'Points reversed for return '||s.invoice_number,(select auth.uid())); end if;
    if redeemed_restore>0 then insert into public.customer_loyalty_ledger(business_id,customer_id,source_type,source_id,entry_type,points_delta,note,created_by) values(p_business_id,s.customer_id,'sale_return',return_id,'redeemed_restored',redeemed_restore,'Redeemed points restored for return '||s.invoice_number,(select auth.uid())); end if;
    update public.sales set loyalty_points_earned_reversed=loyalty_points_earned_reversed+earned_reverse,loyalty_points_restored=loyalty_points_restored+redeemed_restore where id=p_sale_id;
  end if;
  update public.sales set returned_total=returned_total+ret_total,refunded_amount=refunded_amount+refund_amount,status=case when returned_total+ret_total>=total then 'refunded' when returned_total+ret_total>0 then 'partially_refunded' else status end where id=p_sale_id;
  return return_id;
end $$;
revoke all on function public.return_business_sale(uuid,uuid,uuid,jsonb,text,text,text) from public;
grant execute on function public.return_business_sale(uuid,uuid,uuid,jsonb,text,text,text) to authenticated;
notify pgrst,'reload schema';
