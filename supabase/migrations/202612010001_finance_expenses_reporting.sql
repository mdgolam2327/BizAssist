-- Finance reporting and expense records. Existing sale, purchase, and payment tables remain authoritative.

create table public.expense_categories (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null check(char_length(trim(name)) between 1 and 80),
  created_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,name)
);
create index expense_categories_business_idx on public.expense_categories(business_id,lower(name));

create table public.business_expenses (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
  category_id uuid, category_name text not null, amount numeric(14,2) not null check(amount>0),
  payment_method text not null check(payment_method in ('cash','card','upi','bank_transfer','other')),
  payment_method_label text, expense_date date not null, payee text, notes text, reference text,
  receipt_path text, request_key uuid not null, created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,request_key),
  foreign key(business_id,category_id) references public.expense_categories(business_id,id)
);
create index business_expenses_date_idx on public.business_expenses(business_id,expense_date desc,created_at desc);
create index business_expenses_category_idx on public.business_expenses(business_id,category_id,expense_date desc);

create table public.business_other_income (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
  description text not null check(char_length(trim(description)) between 1 and 160), amount numeric(14,2) not null check(amount>0),
  income_date date not null, payment_method text not null check(payment_method in ('cash','card','upi','bank_transfer','other')),
  payment_method_label text, reference text, notes text, request_key uuid not null, created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(), unique(business_id,id), unique(business_id,request_key)
);
create index business_other_income_date_idx on public.business_other_income(business_id,income_date desc);

create table public.business_finance_audit (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
  actor_id uuid references auth.users(id), record_type text not null check(record_type in ('expense','expense_category','other_income')),
  record_id uuid not null, operation text not null check(operation in ('insert','update')),
  old_values jsonb, new_values jsonb, created_at timestamptz not null default now()
);
create index business_finance_audit_idx on public.business_finance_audit(business_id,created_at desc);

alter table public.sale_items add column estimated_unit_cost numeric(14,2) check(estimated_unit_cost is null or estimated_unit_cost>=0);
create or replace function public.snapshot_sale_item_cost()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.estimated_unit_cost is null then
    select p.purchase_price into new.estimated_unit_cost from public.products p
    where p.business_id=new.business_id and p.id=new.product_id;
  end if;
  return new;
end $$;
create trigger sale_items_cost_snapshot before insert on public.sale_items
for each row execute function public.snapshot_sale_item_cost();

create or replace function public.audit_business_finance_change()
returns trigger language plpgsql security definer set search_path='' as $$
declare bid uuid; rid uuid; operation_name text; old_json jsonb; new_json jsonb; kind text;
begin
  if tg_table_name='business_expenses' then kind:='expense'; elsif tg_table_name='expense_categories' then kind:='expense_category'; else kind:='other_income'; end if;
  if tg_op='INSERT' then bid:=new.business_id;rid:=new.id;operation_name:='insert';new_json:=to_jsonb(new);
  else bid:=new.business_id;rid:=new.id;operation_name:='update';old_json:=to_jsonb(old);new_json:=to_jsonb(new); end if;
  insert into public.business_finance_audit(business_id,actor_id,record_type,record_id,operation,old_values,new_values)
  values(bid,(select auth.uid()),kind,rid,operation_name,old_json,new_json);
  return new;
end $$;
create trigger audit_business_expenses after insert or update on public.business_expenses for each row execute function public.audit_business_finance_change();
create trigger audit_expense_categories after insert or update on public.expense_categories for each row execute function public.audit_business_finance_change();
create trigger audit_business_other_income after insert on public.business_other_income for each row execute function public.audit_business_finance_change();

alter table public.expense_categories enable row level security;
alter table public.business_expenses enable row level security;
alter table public.business_other_income enable row level security;
alter table public.business_finance_audit enable row level security;
create policy "members read expense categories" on public.expense_categories for select to authenticated using(public.is_business_member(business_id));
create policy "members read expenses" on public.business_expenses for select to authenticated using(public.is_business_member(business_id));
create policy "members read other income" on public.business_other_income for select to authenticated using(public.is_business_member(business_id));
create policy "managers read finance audit" on public.business_finance_audit for select to authenticated using(public.has_business_role(business_id,array['owner','manager','accountant']));
grant select on public.expense_categories,public.business_expenses,public.business_other_income,public.business_finance_audit to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('business-expense-receipts','business-expense-receipts',false,5242880,array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict(id) do update set public=false,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp','application/pdf'];
create policy "business members read expense receipts" on storage.objects for select to authenticated
using(bucket_id='business-expense-receipts' and public.is_business_member((storage.foldername(name))[1]::uuid));
create policy "finance managers upload expense receipts" on storage.objects for insert to authenticated
with check(bucket_id='business-expense-receipts' and public.has_business_role((storage.foldername(name))[1]::uuid,array['owner','manager','accountant']));
create policy "finance managers delete expense receipts" on storage.objects for delete to authenticated
using(bucket_id='business-expense-receipts' and public.has_business_role((storage.foldername(name))[1]::uuid,array['owner','manager','accountant']));

create or replace function public.save_expense_category(p_business_id uuid,p_category_id uuid,p_name text)
returns uuid language plpgsql security definer set search_path='' as $$
declare result_id uuid; caller_role text;
begin
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','accountant') then raise exception 'Not authorized to manage expense categories'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='expenses' and enabled) then raise exception 'Expenses module is disabled'; end if;
  if length(trim(coalesce(p_name,''))) not between 1 and 80 then raise exception 'Enter a valid expense category'; end if;
  if p_category_id is null then insert into public.expense_categories(business_id,name) values(p_business_id,trim(p_name)) on conflict(business_id,name) do update set name=excluded.name returning id into result_id;
  else update public.expense_categories set name=trim(p_name) where business_id=p_business_id and id=p_category_id returning id into result_id; if not found then raise exception 'Expense category not found'; end if; end if;
  return result_id;
end $$;
revoke all on function public.save_expense_category(uuid,uuid,text) from public;
grant execute on function public.save_expense_category(uuid,uuid,text) to authenticated;

create or replace function public.save_business_expense(
  p_business_id uuid,p_expense_id uuid,p_request_key uuid,p_category_id uuid,p_category_name text,p_amount numeric,
  p_payment_method text,p_payment_method_label text,p_expense_date date,p_payee text,p_notes text,p_reference text,p_receipt_path text
) returns uuid language plpgsql security definer set search_path='' as $$
declare caller_role text; v_category_name text; result_id uuid;
begin
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','accountant') then raise exception 'Not authorized to manage expenses'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='expenses' and enabled) then raise exception 'Expenses module is disabled'; end if;
  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) or p_expense_date is null or p_request_key is null or length(coalesce(p_payee,''))>160 or length(coalesce(p_notes,''))>2000 or length(coalesce(p_reference,''))>120 or length(coalesce(p_payment_method_label,''))>80 then raise exception 'Invalid expense details'; end if;
  if p_payment_method is null or p_payment_method not in ('cash','card','upi','bank_transfer','other') or (p_payment_method='other' and length(trim(coalesce(p_payment_method_label,'')))=0) then raise exception 'Invalid expense payment method'; end if;
  if p_expense_id is null and exists(select 1 from public.business_expenses where business_id=p_business_id and request_key=p_request_key) then select id into result_id from public.business_expenses where business_id=p_business_id and request_key=p_request_key; return result_id; end if;
  if p_category_id is not null then select name into v_category_name from public.expense_categories where business_id=p_business_id and id=p_category_id; if not found then raise exception 'Expense category not found'; end if;
  else v_category_name:=nullif(trim(coalesce(p_category_name,'')),''); if v_category_name is null or length(v_category_name)>80 then raise exception 'Choose an expense category'; end if; end if;
  if p_receipt_path is not null and p_receipt_path !~ ('^'||p_business_id::text||'/[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|png|webp|pdf)$') then raise exception 'Invalid receipt file'; end if;
  if p_expense_id is null then
    insert into public.business_expenses(business_id,category_id,category_name,amount,payment_method,payment_method_label,expense_date,payee,notes,reference,receipt_path,request_key,created_by,updated_by)
    values(p_business_id,p_category_id,v_category_name,p_amount,p_payment_method,nullif(trim(p_payment_method_label),''),p_expense_date,nullif(trim(p_payee),''),nullif(trim(p_notes),''),nullif(trim(p_reference),''),p_receipt_path,p_request_key,(select auth.uid()),(select auth.uid())) returning id into result_id;
  else
    update public.business_expenses set category_id=p_category_id,category_name=v_category_name,amount=p_amount,payment_method=p_payment_method,payment_method_label=nullif(trim(p_payment_method_label),''),expense_date=p_expense_date,payee=nullif(trim(p_payee),''),notes=nullif(trim(p_notes),''),reference=nullif(trim(p_reference),''),receipt_path=p_receipt_path,updated_by=(select auth.uid()),updated_at=now()
    where business_id=p_business_id and id=p_expense_id returning id into result_id;
    if not found then raise exception 'Expense not found'; end if;
  end if;
  return result_id;
end $$;
revoke all on function public.save_business_expense(uuid,uuid,uuid,uuid,text,numeric,text,text,date,text,text,text,text) from public;
grant execute on function public.save_business_expense(uuid,uuid,uuid,uuid,text,numeric,text,text,date,text,text,text,text) to authenticated;

create or replace function public.save_business_other_income(
  p_business_id uuid,p_request_key uuid,p_description text,p_amount numeric,p_income_date date,p_payment_method text,p_method_label text,p_reference text,p_notes text
) returns uuid language plpgsql security definer set search_path='' as $$
declare caller_role text; result_id uuid;
begin
  select bm.role into caller_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=(select auth.uid());
  if coalesce(caller_role,'') not in ('owner','manager','accountant') then raise exception 'Not authorized to manage other income'; end if;
  if not exists(select 1 from public.business_modules where business_id=p_business_id and module_id='accounting' and enabled) then raise exception 'Accounting module is disabled'; end if;
  if p_request_key is null or length(trim(coalesce(p_description,''))) not between 1 and 160 or p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) or p_income_date is null or p_payment_method is null or p_payment_method not in ('cash','card','upi','bank_transfer','other') or length(coalesce(p_method_label,''))>80 or length(coalesce(p_reference,''))>120 or length(coalesce(p_notes,''))>2000 then raise exception 'Invalid income details'; end if;
  if p_payment_method='other' and length(trim(coalesce(p_method_label,'')))=0 then raise exception 'Name the other payment method'; end if;
  select id into result_id from public.business_other_income where business_id=p_business_id and request_key=p_request_key;
  if result_id is not null then return result_id; end if;
  insert into public.business_other_income(business_id,description,amount,income_date,payment_method,payment_method_label,reference,notes,request_key,created_by)
  values(p_business_id,trim(p_description),p_amount,p_income_date,p_payment_method,nullif(trim(p_method_label),''),nullif(trim(p_reference),''),nullif(trim(p_notes),''),p_request_key,(select auth.uid())) returning id into result_id;
  return result_id;
end $$;
revoke all on function public.save_business_other_income(uuid,uuid,text,numeric,date,text,text,text,text) from public;
grant execute on function public.save_business_other_income(uuid,uuid,text,numeric,date,text,text,text,text) to authenticated;

create or replace function public.get_business_finance_summary(p_business_id uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare tz text; result jsonb;
begin
  if not public.is_business_member(p_business_id) then raise exception 'Not authorized'; end if;
  if p_from is null or p_to is null or p_to<p_from or p_to-p_from>3660 then raise exception 'Invalid finance report range'; end if;
  select timezone into tz from public.businesses where id=p_business_id;
  with sale_totals as (
    select count(*) invoices,coalesce(sum(s.subtotal),0) gross,coalesce(sum(s.discount_total),0) discounts,coalesce(sum(s.tax_total),0) taxes,
      coalesce(sum(s.returned_total),0) returns,coalesce(sum(s.total-s.returned_total),0) net_including_tax,
      coalesce(sum(s.paid_amount-s.refunded_amount),0) collected,coalesce(sum(s.due_amount),0) dues
    from public.sales s where s.business_id=p_business_id and (s.created_at at time zone tz)::date between p_from and p_to and s.status not in ('void','cancelled')
  ), purchase_totals as (
    select coalesce(sum(i.total),0) total,coalesce(sum(i.paid_amount),0) paid,coalesce(sum(i.due_amount),0) dues
    from public.purchase_invoices i where i.business_id=p_business_id and i.invoice_date between p_from and p_to
  ), expense_totals as (
    select coalesce(sum(e.amount),0) total from public.business_expenses e where e.business_id=p_business_id and e.expense_date between p_from and p_to
  ), income_totals as (
    select coalesce(sum(i.amount),0) total from public.business_other_income i where i.business_id=p_business_id and i.income_date between p_from and p_to
  ), cost_totals as (
    select coalesce(sum(si.estimated_unit_cost*greatest(si.quantity-coalesce(ret.qty,0),0)),0) amount,
      coalesce(sum(si.quantity),0) sold_qty,coalesce(sum(si.quantity) filter(where si.estimated_unit_cost is not null),0) costed_qty
    from public.sale_items si join public.sales s on s.business_id=si.business_id and s.id=si.sale_id
    left join lateral (select sum(ri.quantity) qty from public.sale_return_items ri where ri.business_id=si.business_id and ri.sale_item_id=si.id and ri.restocked) ret on true
    where si.business_id=p_business_id and (s.created_at at time zone tz)::date between p_from and p_to and s.status not in ('void','cancelled')
  ), revenue_totals as (
    select coalesce(sum(si.line_total-coalesce(ret.value,0)-si.tax_amount*greatest(si.quantity-coalesce(ret.qty,0),0)/si.quantity),0) amount
    from public.sale_items si join public.sales s on s.business_id=si.business_id and s.id=si.sale_id
    left join lateral (select sum(ri.quantity) qty,sum(ri.returned_value) value from public.sale_return_items ri where ri.business_id=si.business_id and ri.sale_item_id=si.id) ret on true
    where si.business_id=p_business_id and (s.created_at at time zone tz)::date between p_from and p_to and s.status not in ('void','cancelled')
  ), refund_totals as (
    select coalesce((select sum(r.refund_amount) from public.sale_returns r join public.sales s on s.business_id=r.business_id and s.id=r.sale_id where r.business_id=p_business_id and (r.created_at at time zone tz)::date between p_from and p_to),0) customer_refunds,
      coalesce((select sum(r.total_amount) from public.purchase_returns r where r.business_id=p_business_id and r.settlement_type='refund' and (r.created_at at time zone tz)::date between p_from and p_to),0) supplier_refunds
  )
  select jsonb_build_object(
    'gross_sales',st.gross,'discounts',st.discounts,'taxes',st.taxes,'returns',st.returns,'net_sales_including_tax',st.net_including_tax,
    'payments_received',coalesce((select sum(p.amount) from public.sale_payments p where p.business_id=p_business_id and (p.created_at at time zone tz)::date between p_from and p_to),0),
    'customer_dues',coalesce((select sum(s.due_amount) from public.sales s where s.business_id=p_business_id and s.status not in ('void','cancelled')),0),
    'purchases',pt.total,'supplier_payments',coalesce((select sum(p.amount) from public.purchase_payments p where p.business_id=p_business_id and (p.created_at at time zone tz)::date between p_from and p_to),0),
    'supplier_dues',coalesce((select sum(i.due_amount) from public.purchase_invoices i where i.business_id=p_business_id),0),
    'expenses',et.total,'other_income',it.total,'customer_refunds',rt.customer_refunds,'supplier_refunds',rt.supplier_refunds,
    'net_sales_before_tax',rv.amount,'estimated_cogs',ct.amount,'sold_quantity',ct.sold_qty,'costed_quantity',ct.costed_qty,
    'gross_profit_estimate',rv.amount-ct.amount,'net_profit_estimate',rv.amount-ct.amount-et.total+it.total,
    'cost_coverage_percent',case when ct.sold_qty=0 then 100 else round(ct.costed_qty*100/ct.sold_qty,1) end,
    'invoice_count',st.invoices,'purchase_invoice_total',pt.total,'purchase_paid',pt.paid
  ) into result from sale_totals st cross join purchase_totals pt cross join expense_totals et cross join income_totals it cross join cost_totals ct cross join revenue_totals rv cross join refund_totals rt;
  return result;
end $$;
revoke all on function public.get_business_finance_summary(uuid,date,date) from public;
grant execute on function public.get_business_finance_summary(uuid,date,date) to authenticated;

create or replace function public.get_business_sales_breakdown(p_business_id uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare tz text; result jsonb;
begin
  if not public.is_business_member(p_business_id) then raise exception 'Not authorized'; end if;
  if p_from is null or p_to is null or p_to<p_from or p_to-p_from>3660 then raise exception 'Invalid sales report range'; end if;
  select timezone into tz from public.businesses where id=p_business_id;
  select jsonb_build_object(
    'daily',coalesce((select jsonb_agg(x order by x.day) from (select (s.created_at at time zone tz)::date day,sum(s.total-s.returned_total) net_sales,count(*) invoices from public.sales s where s.business_id=p_business_id and (s.created_at at time zone tz)::date between p_from and p_to and s.status not in ('void','cancelled') group by 1) x),'[]'::jsonb),
    'products',coalesce((select jsonb_agg(x order by x.net_sales desc) from (select si.product_name name,si.product_sku sku,sum(si.quantity-coalesce(r.qty,0)) quantity,sum(si.line_total-coalesce(r.value,0)) net_sales from public.sale_items si join public.sales s on s.business_id=si.business_id and s.id=si.sale_id left join lateral(select sum(ri.quantity) qty,sum(ri.returned_value) value from public.sale_return_items ri where ri.business_id=si.business_id and ri.sale_item_id=si.id) r on true where si.business_id=p_business_id and (s.created_at at time zone tz)::date between p_from and p_to and s.status not in ('void','cancelled') group by si.id order by net_sales desc limit 50) x),'[]'::jsonb),
    'categories',coalesce((select jsonb_agg(x order by x.net_sales desc) from (select coalesce(c.name,'Uncategorized') name,sum(si.quantity-coalesce(r.qty,0)) quantity,sum(si.line_total-coalesce(r.value,0)) net_sales from public.sale_items si join public.sales s on s.business_id=si.business_id and s.id=si.sale_id join public.products p on p.business_id=si.business_id and p.id=si.product_id left join public.product_categories c on c.business_id=p.business_id and c.id=p.category_id left join lateral(select sum(ri.quantity) qty,sum(ri.returned_value) value from public.sale_return_items ri where ri.business_id=si.business_id and ri.sale_item_id=si.id) r on true where si.business_id=p_business_id and (s.created_at at time zone tz)::date between p_from and p_to and s.status not in ('void','cancelled') group by c.name) x),'[]'::jsonb),
    'customers',coalesce((select jsonb_agg(x order by x.net_sales desc) from (select s.customer_name name,count(*) invoices,sum(s.total-s.returned_total) net_sales,sum(s.paid_amount-s.refunded_amount) collected,sum(s.due_amount) due from public.sales s where s.business_id=p_business_id and (s.created_at at time zone tz)::date between p_from and p_to and s.status not in ('void','cancelled') group by s.customer_name order by net_sales desc limit 50) x),'[]'::jsonb),
    'payment_methods',coalesce((select jsonb_agg(x order by x.amount desc) from (select p.method,p.method_label,sum(p.amount) amount from public.sale_payments p where p.business_id=p_business_id and (p.created_at at time zone tz)::date between p_from and p_to group by p.method,p.method_label) x),'[]'::jsonb)
  ) into result;
  return result;
end $$;
revoke all on function public.get_business_sales_breakdown(uuid,date,date) from public;
grant execute on function public.get_business_sales_breakdown(uuid,date,date) to authenticated;

create or replace function public.get_business_cashflow_summary(p_business_id uuid,p_from date,p_to date,p_method text default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare tz text; result jsonb;
begin
  if not public.is_business_member(p_business_id) then raise exception 'Not authorized'; end if;
  if p_from is null or p_to is null or p_to<p_from or p_to-p_from>3660 then raise exception 'Invalid cash flow range'; end if;
  if p_method is not null and p_method not in ('cash','card','upi','bank_transfer','other') then raise exception 'Invalid payment method'; end if;
  select timezone into tz from public.businesses where id=p_business_id;
  select jsonb_build_object(
    'customer_payments',coalesce((select sum(p.amount) from public.sale_payments p where p.business_id=p_business_id and (p.created_at at time zone tz)::date between p_from and p_to and (p_method is null or p.method=p_method)),0),
    'supplier_payments',coalesce((select sum(p.amount) from public.purchase_payments p where p.business_id=p_business_id and (p.created_at at time zone tz)::date between p_from and p_to and (p_method is null or p.method=p_method)),0),
    'expenses',coalesce((select sum(e.amount) from public.business_expenses e where e.business_id=p_business_id and e.expense_date between p_from and p_to and (p_method is null or e.payment_method=p_method)),0),
    'customer_refunds',coalesce((select sum(f.amount) from public.sale_refunds f where f.business_id=p_business_id and (f.created_at at time zone tz)::date between p_from and p_to and (p_method is null or f.method=p_method)),0),
    'supplier_refunds',coalesce((select sum(r.total_amount) from public.purchase_returns r where r.business_id=p_business_id and r.settlement_type='refund' and (r.created_at at time zone tz)::date between p_from and p_to and (p_method is null or p_method='other')),0),
    'other_income',coalesce((select sum(i.amount) from public.business_other_income i where i.business_id=p_business_id and i.income_date between p_from and p_to and (p_method is null or i.payment_method=p_method)),0)
  ) into result;
  return result;
end $$;
revoke all on function public.get_business_cashflow_summary(uuid,date,date,text) from public;
grant execute on function public.get_business_cashflow_summary(uuid,date,date,text) to authenticated;

create or replace view public.business_financial_transactions with (security_invoker=true) as
select p.business_id,p.id transaction_id,'sale_payment'::text transaction_type,(p.created_at at time zone b.timezone)::date transaction_date,p.reference,
  'Retail payment '||s.invoice_number description,p.amount amount,p.method payment_method,p.method_label,
  s.customer_name related_party,s.invoice_number related_reference
from public.sale_payments p join public.sales s on s.business_id=p.business_id and s.id=p.sale_id join public.businesses b on b.id=p.business_id
union all
select p.business_id,p.id,'supplier_payment',(p.created_at at time zone b.timezone)::date,p.reference,'Supplier payment '||i.invoice_number,-p.amount,p.method,p.method_label,i.supplier_name,i.invoice_number
from public.purchase_payments p join public.purchase_invoices i on i.business_id=p.business_id and i.id=p.purchase_invoice_id join public.businesses b on b.id=p.business_id
union all
select e.business_id,e.id,'expense',e.expense_date,e.reference,e.category_name||coalesce(' · '||e.payee,''),-e.amount,e.payment_method,e.payment_method_label,e.payee,e.reference
from public.business_expenses e
union all
select r.business_id,f.id,'customer_refund',(f.created_at at time zone b.timezone)::date,f.reference,'Customer refund '||s.invoice_number,-f.amount,f.method,f.method_label,s.customer_name,s.invoice_number
from public.sale_refunds f join public.sale_returns r on r.id=f.return_id and r.business_id=f.business_id join public.sales s on s.id=r.sale_id and s.business_id=r.business_id join public.businesses b on b.id=r.business_id
union all
select r.business_id,r.id,'supplier_refund',(r.created_at at time zone b.timezone)::date,r.supplier_credit_reference,'Supplier refund '||r.return_number,r.total_amount,'other'::text,null::text,r.supplier_name,r.return_number
from public.purchase_returns r join public.businesses b on b.id=r.business_id where r.settlement_type='refund'
union all
select i.business_id,i.id,'other_income',i.income_date,i.reference,i.description,i.amount,i.payment_method,i.payment_method_label,null::text,i.reference
from public.business_other_income i;
grant select on public.business_financial_transactions to authenticated;

notify pgrst,'reload schema';
