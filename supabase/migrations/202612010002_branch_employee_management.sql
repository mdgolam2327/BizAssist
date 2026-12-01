-- Multi-branch, warehouse, employee, permissions, stock transfers, and activity audit.
-- Existing sales/purchases are intentionally left with branch_id NULL.

create table public.business_branches (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 1 and 120),
  code text not null check (char_length(trim(code)) between 1 and 24),
  address text, phone text, contact_person text,
  status text not null default 'active' check (status in ('active','inactive')),
  opening_date date, notes text,
  is_default boolean not null default false,
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (business_id,id), unique (business_id,code)
);
create unique index business_branches_one_default on public.business_branches(business_id) where is_default;

-- Create a conservative default branch for each existing business. No historical
-- sales or purchases are assigned to it. Existing warehouses are assigned because
-- their existing stock ledger already identifies the warehouse.
insert into public.business_branches(business_id,name,code,is_default,created_by)
select b.id,'Main branch','MAIN',true,b.created_by from public.businesses b
where b.archived_at is null
on conflict (business_id,code) do nothing;

alter table public.business_members add column active_branch_id uuid;
alter table public.warehouses add column branch_id uuid;
alter table public.warehouses add column parent_warehouse_id uuid;
alter table public.warehouses add column status text not null default 'active' check (status in ('active','inactive'));
alter table public.warehouses add column is_main boolean not null default false;
alter table public.warehouses add column manager_name text;
alter table public.warehouses add column phone text;
update public.warehouses w set branch_id=b.id,is_main=(w.name='Main warehouse')
from public.business_branches b where b.business_id=w.business_id and b.is_default;
insert into public.warehouses(business_id,name,branch_id,is_main)
select b.business_id,'Main warehouse',b.id,true from public.business_branches b
where b.is_default and not exists(select 1 from public.warehouses w where w.business_id=b.business_id and w.branch_id=b.id and w.is_main);
alter table public.warehouses add constraint warehouses_branch_fk foreign key(business_id,branch_id) references public.business_branches(business_id,id);
alter table public.warehouses add constraint warehouses_parent_fk foreign key(business_id,parent_warehouse_id) references public.warehouses(business_id,id);
alter table public.business_members add constraint business_members_active_branch_fk foreign key(business_id,active_branch_id) references public.business_branches(business_id,id);
create index warehouses_branch_idx on public.warehouses(business_id,branch_id,status);
create index business_members_active_branch_idx on public.business_members(business_id,active_branch_id);
update public.business_members bm set active_branch_id=b.id from public.business_branches b where b.business_id=bm.business_id and b.is_default;

create table public.employee_profiles (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  full_name text not null check(char_length(trim(full_name)) between 1 and 160),
  email text, phone text, job_title text,
  role text not null default 'staff' check(role in ('owner','manager','cashier','staff')),
  status text not null default 'active' check(status in ('active','inactive','invited')),
  created_by uuid not null references auth.users(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,user_id)
);
create table public.employee_branch_assignments (
  business_id uuid not null, employee_id uuid not null, branch_id uuid not null,
  created_at timestamptz not null default now(), created_by uuid not null references auth.users(id),
  primary key(business_id,employee_id,branch_id),
  foreign key(business_id,employee_id) references public.employee_profiles(business_id,id) on delete cascade,
  foreign key(business_id,branch_id) references public.business_branches(business_id,id) on delete cascade
);
create index employee_profiles_business_idx on public.employee_profiles(business_id,status,full_name);

create table public.business_role_permissions (
  business_id uuid not null references public.businesses(id) on delete cascade,
  role text not null check(role in ('owner','manager','cashier','staff')),
  permission text not null check(permission in ('dashboard.view','inventory.view','products.manage','stock.adjust','sales.pos','sales.discount','sales.return','purchases.manage','supplier_payments.manage','finance.view','expenses.manage','reports.view','wholesale.manage','branches.manage','employees.manage','settings.manage')),
  allowed boolean not null default false, updated_by uuid references auth.users(id), updated_at timestamptz not null default now(),
  primary key(business_id,role,permission)
);
insert into public.business_role_permissions(business_id,role,permission,allowed)
select b.id,r.role,p.permission,case
  when r.role='owner' then true
  when r.role='manager' then true
  when r.role='cashier' then p.permission in ('dashboard.view','inventory.view','sales.pos')
  else p.permission in ('dashboard.view','inventory.view') end
from public.businesses b cross join (values('owner'),('manager'),('cashier'),('staff')) r(role)
cross join (values('dashboard.view'),('inventory.view'),('products.manage'),('stock.adjust'),('sales.pos'),('sales.discount'),('sales.return'),('purchases.manage'),('supplier_payments.manage'),('finance.view'),('expenses.manage'),('reports.view'),('wholesale.manage'),('branches.manage'),('employees.manage'),('settings.manage')) p(permission)
on conflict do nothing;

create table public.business_activity_log (
  id bigint generated always as identity primary key,
  business_id uuid not null references public.businesses(id) on delete cascade,
  branch_id uuid, member_user_id uuid references auth.users(id) on delete set null,
  action_type text not null, record_type text, record_id uuid,
  metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
  occurred_at timestamptz not null default now(),
  foreign key(business_id,branch_id) references public.business_branches(business_id,id)
);
create index business_activity_log_recent_idx on public.business_activity_log(business_id,occurred_at desc);
create index business_activity_log_branch_idx on public.business_activity_log(business_id,branch_id,occurred_at desc);

create table public.branch_stock_transfers (
  id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete cascade,
  transfer_number text not null, source_branch_id uuid not null, destination_branch_id uuid not null,
  source_warehouse_id uuid not null, destination_warehouse_id uuid not null,
  status text not null default 'draft' check(status in ('draft','pending','in_transit','partially_received','received','cancelled')),
  notes text, request_key uuid not null, created_by uuid not null references auth.users(id),
  submitted_at timestamptz, completed_at timestamptz, cancelled_at timestamptz, created_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,transfer_number), unique(business_id,request_key),
  foreign key(business_id,source_branch_id) references public.business_branches(business_id,id),
  foreign key(business_id,destination_branch_id) references public.business_branches(business_id,id),
  foreign key(business_id,source_warehouse_id) references public.warehouses(business_id,id),
  foreign key(business_id,destination_warehouse_id) references public.warehouses(business_id,id),
  check(source_branch_id<>destination_branch_id), check(source_warehouse_id<>destination_warehouse_id)
);
create sequence public.branch_transfer_number_seq;
create table public.branch_stock_transfer_items (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, transfer_id uuid not null,
  product_id uuid not null, batch_id uuid, quantity_sent numeric(14,3) not null check(quantity_sent>0),
  quantity_accepted numeric(14,3) not null default 0 check(quantity_accepted>=0),
  quantity_rejected numeric(14,3) not null default 0 check(quantity_rejected>=0),
  unit_cost numeric(14,2), created_at timestamptz not null default now(),
  unique(business_id,id), unique(business_id,transfer_id,product_id,batch_id),
  foreign key(business_id,transfer_id) references public.branch_stock_transfers(business_id,id) on delete cascade,
  foreign key(business_id,product_id) references public.products(business_id,id),
  foreign key(business_id,product_id,batch_id) references public.product_batches(business_id,product_id,id),
  check(quantity_accepted+quantity_rejected<=quantity_sent)
);
create table public.branch_stock_transfer_events (
  id uuid primary key default gen_random_uuid(), business_id uuid not null, transfer_id uuid not null,
  item_id uuid not null, accepted_delta numeric(14,3) not null default 0 check(accepted_delta>=0),
  rejected_delta numeric(14,3) not null default 0 check(rejected_delta>=0), rejection_reason text,
  request_key uuid not null, processed_by uuid not null references auth.users(id), created_at timestamptz not null default now(),
  foreign key(business_id,transfer_id) references public.branch_stock_transfers(business_id,id),
  foreign key(business_id,item_id) references public.branch_stock_transfer_items(business_id,id), unique(business_id,request_key),
  check(accepted_delta+rejected_delta>0)
);
create index branch_transfers_source_idx on public.branch_stock_transfers(business_id,source_branch_id,created_at desc);
create index branch_transfers_destination_idx on public.branch_stock_transfers(business_id,destination_branch_id,created_at desc);

alter table public.sales add column branch_id uuid;
alter table public.purchase_orders add column branch_id uuid;
alter table public.purchase_invoices add column branch_id uuid;
alter table public.business_expenses add column branch_id uuid;
alter table public.sales add constraint sales_branch_fk foreign key(business_id,branch_id) references public.business_branches(business_id,id);
alter table public.purchase_orders add constraint purchase_orders_branch_fk foreign key(business_id,branch_id) references public.business_branches(business_id,id);
alter table public.purchase_invoices add constraint purchase_invoices_branch_fk foreign key(business_id,branch_id) references public.business_branches(business_id,id);
alter table public.business_expenses add constraint business_expenses_branch_fk foreign key(business_id,branch_id) references public.business_branches(business_id,id);
create index sales_business_branch_idx on public.sales(business_id,branch_id,created_at desc);
create index purchase_orders_business_branch_idx on public.purchase_orders(business_id,branch_id,created_at desc);
create index purchase_invoices_business_branch_idx on public.purchase_invoices(business_id,branch_id,created_at desc);
create index business_expenses_branch_idx on public.business_expenses(business_id,branch_id,expense_date desc);

create or replace function public.has_business_permission(p_business_id uuid,p_permission text)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.business_members m where m.business_id=p_business_id and m.user_id=(select auth.uid()) and m.role='owner')
  or (exists(select 1 from public.business_members m where m.business_id=p_business_id and m.user_id=(select auth.uid()) and m.role='manager')
      and not exists(select 1 from public.employee_profiles e where e.business_id=p_business_id and e.user_id=(select auth.uid())))
  or exists(select 1 from public.business_members m join public.employee_profiles e on e.business_id=m.business_id and e.user_id=m.user_id and e.status='active'
    join public.business_role_permissions p on p.business_id=e.business_id and p.role=e.role
    where m.business_id=p_business_id and m.user_id=(select auth.uid()) and p.permission=p_permission and p.allowed)
$$;
create or replace function public.has_branch_access(p_business_id uuid,p_branch_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select public.has_business_role(p_business_id,array['owner','manager'])
  or exists(select 1 from public.business_members m where m.business_id=p_business_id and m.user_id=(select auth.uid()) and m.active_branch_id=p_branch_id)
  or exists(select 1 from public.business_members m join public.employee_profiles e on e.business_id=m.business_id and e.user_id=m.user_id
    join public.employee_branch_assignments a on a.business_id=e.business_id and a.employee_id=e.id
    where m.business_id=p_business_id and m.user_id=(select auth.uid()) and a.branch_id=p_branch_id and e.status='active')
$$;
create or replace function public.set_active_business_branch(p_business_id uuid,p_branch_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  if not public.is_business_member(p_business_id) or not public.has_branch_access(p_business_id,p_branch_id) then raise exception 'Not authorized'; end if;
  if not exists(select 1 from public.business_branches where business_id=p_business_id and id=p_branch_id and status='active') then raise exception 'Branch is inactive'; end if;
  update public.business_members set active_branch_id=p_branch_id where business_id=p_business_id and user_id=(select auth.uid());
end $$;
revoke all on function public.has_business_permission(uuid,text),public.has_branch_access(uuid,uuid),public.set_active_business_branch(uuid,uuid) from public;
grant execute on function public.has_business_permission(uuid,text),public.has_branch_access(uuid,uuid),public.set_active_business_branch(uuid,uuid) to authenticated;

create or replace function public.ensure_default_business_branch(p_business_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid; actor uuid;
begin
  actor:=(select auth.uid());
  select id into result from public.business_branches where business_id=p_business_id and is_default;
  if result is null then
    insert into public.business_branches(business_id,name,code,is_default,created_by)
    values(p_business_id,'Main branch','MAIN',true,actor) returning id into result;
  end if;
  return result;
end $$;
create or replace function public.create_default_branch_for_business()
returns trigger language plpgsql security definer set search_path='' as $$
declare branch uuid;
begin
 insert into public.business_branches(business_id,name,code,is_default,created_by) values(new.id,'Main branch','MAIN',true,new.created_by) returning id into branch;
 insert into public.warehouses(business_id,name,branch_id,is_main) values(new.id,'Main warehouse',branch,true);
 return new;
end $$;
create trigger businesses_create_default_branch after insert on public.businesses for each row execute function public.create_default_branch_for_business();

create or replace function public.assign_new_warehouse_branch()
returns trigger language plpgsql security definer set search_path='' as $$
declare selected_branch uuid;
begin
 if new.branch_id is null then
   select active_branch_id into selected_branch from public.business_members where business_id=new.business_id and user_id=(select auth.uid());
   if selected_branch is null then select id into selected_branch from public.business_branches where business_id=new.business_id and is_default; end if;
   new.branch_id:=selected_branch;
 end if;
 if new.name='Main warehouse' and not exists(select 1 from public.warehouses where business_id=new.business_id and branch_id=new.branch_id and is_main) then new.is_main:=true; end if;
 return new;
end $$;
create trigger warehouses_assign_branch before insert on public.warehouses for each row execute function public.assign_new_warehouse_branch();

create or replace function public.branch_stock_movement_guard()
returns trigger language plpgsql security definer set search_path='' as $$
declare selected_branch uuid; target_branch uuid; existing numeric;
begin
  if new.branch_id is null then
    select active_branch_id into selected_branch from public.business_members where business_id=new.business_id and user_id=(select auth.uid());
    if selected_branch is not null and exists(select 1 from public.warehouses w where w.business_id=new.business_id and w.id=new.warehouse_id and w.name='Main warehouse') then
      select id into new.warehouse_id from public.warehouses where business_id=new.business_id and branch_id=selected_branch and status='active' and is_main order by created_at limit 1;
    end if;
    select branch_id into target_branch from public.warehouses where business_id=new.business_id and id=new.warehouse_id;
    new.branch_id:=target_branch;
  end if;
  if new.quantity_delta<0 then
    perform 1 from public.products where business_id=new.business_id and id=new.product_id for update;
    select coalesce(sum(quantity_delta),0) into existing from public.stock_movements where business_id=new.business_id and product_id=new.product_id and warehouse_id=new.warehouse_id and batch_id is not distinct from new.batch_id;
    if existing+new.quantity_delta<0 then raise exception 'Insufficient stock in this warehouse'; end if;
  end if;
  return new;
end $$;
alter table public.stock_movements add column branch_id uuid;
alter table public.stock_movements add constraint stock_movements_branch_fk foreign key(business_id,branch_id) references public.business_branches(business_id,id);
update public.stock_movements sm set branch_id=w.branch_id from public.warehouses w where w.business_id=sm.business_id and w.id=sm.warehouse_id;
create index stock_movements_branch_idx on public.stock_movements(business_id,branch_id,occurred_at desc);
create trigger stock_movements_branch_and_stock_guard before insert on public.stock_movements for each row execute function public.branch_stock_movement_guard();

create or replace function public.attribute_new_branch_records()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.branch_id is null then select active_branch_id into new.branch_id from public.business_members where business_id=new.business_id and user_id=(select auth.uid()); end if;
  return new;
end $$;
create trigger sales_set_active_branch before insert on public.sales for each row execute function public.attribute_new_branch_records();
create trigger purchase_orders_set_active_branch before insert on public.purchase_orders for each row execute function public.attribute_new_branch_records();
create trigger purchase_invoices_set_active_branch before insert on public.purchase_invoices for each row execute function public.attribute_new_branch_records();
create trigger expenses_set_active_branch before insert on public.business_expenses for each row execute function public.attribute_new_branch_records();

create or replace function public.create_business_branch(p_business_id uuid,p_name text,p_code text,p_address text,p_phone text,p_contact text,p_opening_date date,p_notes text)
returns uuid language plpgsql security definer set search_path='' as $$
declare branch uuid; actor uuid;
begin
 actor:=(select auth.uid());
 if not public.has_business_permission(p_business_id,'branches.manage') then raise exception 'Not authorized'; end if;
 if nullif(trim(p_name),'') is null or nullif(trim(p_code),'') is null then raise exception 'Branch name and code are required'; end if;
 insert into public.business_branches(business_id,name,code,address,phone,contact_person,opening_date,notes,created_by)
 values(p_business_id,trim(p_name),upper(trim(p_code)),nullif(trim(p_address),''),nullif(trim(p_phone),''),nullif(trim(p_contact),''),p_opening_date,nullif(trim(p_notes),''),actor) returning id into branch;
 insert into public.warehouses(business_id,name,address,branch_id,is_main) values(p_business_id,trim(p_name)||' Main warehouse',nullif(trim(p_address),''),branch,true);
 insert into public.business_activity_log(business_id,branch_id,member_user_id,action_type,record_type,record_id,metadata)
 values(p_business_id,branch,actor,'branch.created','branch',branch,jsonb_build_object('name',trim(p_name),'code',upper(trim(p_code))));
 return branch;
end $$;

create or replace function public.set_business_branch_status(p_business_id uuid,p_branch_id uuid,p_status text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.has_business_permission(p_business_id,'branches.manage') then raise exception 'Not authorized'; end if;
 if p_status not in ('active','inactive') then raise exception 'Invalid branch status'; end if;
 if p_status='inactive' and exists(select 1 from public.branch_stock_transfers where business_id=p_business_id and (source_branch_id=p_branch_id or destination_branch_id=p_branch_id) and status in ('pending','in_transit','partially_received')) then raise exception 'Resolve open transfers before deactivating this branch'; end if;
 update public.business_branches set status=p_status,updated_at=now() where business_id=p_business_id and id=p_branch_id and not (is_default and p_status='inactive');
 if not found then raise exception 'Branch not found or default branch cannot be disabled'; end if;
 insert into public.business_activity_log(business_id,branch_id,member_user_id,action_type,record_type,record_id,metadata)
 values(p_business_id,p_branch_id,(select auth.uid()),'branch.status_changed','branch',p_branch_id,jsonb_build_object('status',p_status));
end $$;

create or replace function public.create_business_warehouse(p_business_id uuid,p_branch_id uuid,p_name text,p_address text,p_parent_id uuid,p_is_main boolean,p_phone text,p_manager text)
returns uuid language plpgsql security definer set search_path='' as $$
declare wid uuid;
begin
 if not public.has_business_permission(p_business_id,'branches.manage') or not public.has_branch_access(p_business_id,p_branch_id) then raise exception 'Not authorized'; end if;
 if not exists(select 1 from public.business_branches where business_id=p_business_id and id=p_branch_id and status='active') then raise exception 'Branch not found'; end if;
 if p_parent_id is not null and not exists(select 1 from public.warehouses where business_id=p_business_id and id=p_parent_id and branch_id=p_branch_id and status='active') then raise exception 'Parent warehouse is invalid'; end if;
 if p_is_main then update public.warehouses set is_main=false where business_id=p_business_id and branch_id=p_branch_id; end if;
 insert into public.warehouses(business_id,name,address,branch_id,parent_warehouse_id,is_main,phone,manager_name)
 values(p_business_id,trim(p_name),nullif(trim(p_address),''),p_branch_id,p_parent_id,coalesce(p_is_main,false),nullif(trim(p_phone),''),nullif(trim(p_manager),'')) returning id into wid;
 insert into public.business_activity_log(business_id,branch_id,member_user_id,action_type,record_type,record_id,metadata)
 values(p_business_id,p_branch_id,(select auth.uid()),'warehouse.created','warehouse',wid,jsonb_build_object('name',trim(p_name)));
 return wid;
end $$;

create or replace function public.set_active_warehouse_status(p_business_id uuid,p_warehouse_id uuid,p_status text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.has_business_permission(p_business_id,'branches.manage') then raise exception 'Not authorized'; end if;
 if p_status not in ('active','inactive') then raise exception 'Invalid status'; end if;
 update public.warehouses set status=p_status where business_id=p_business_id and id=p_warehouse_id and not (is_main and p_status='inactive');
 if not found then raise exception 'Warehouse not found or main warehouse cannot be disabled'; end if;
end $$;

create or replace function public.create_employee_invitation(p_business_id uuid,p_name text,p_email text,p_phone text,p_job_title text,p_role text,p_branch_ids uuid[],p_token_hash text)
returns uuid language plpgsql security definer set search_path='' as $$
declare employee uuid; invite uuid; actor uuid; legacy_role text;
begin
 actor:=(select auth.uid());
 if not public.has_business_permission(p_business_id,'employees.manage') then raise exception 'Not authorized'; end if;
 if p_role not in ('manager','cashier','staff') or nullif(trim(p_name),'') is null or p_token_hash is null then raise exception 'Invalid employee details'; end if;
 legacy_role:=case p_role when 'cashier' then 'sales' when 'staff' then 'delivery' else 'manager' end;
 insert into public.employee_profiles(business_id,full_name,email,phone,job_title,role,status,created_by)
 values(p_business_id,trim(p_name),lower(trim(p_email)),nullif(trim(p_phone),''),nullif(trim(p_job_title),''),p_role,'invited',actor) returning id into employee;
 insert into public.employee_branch_assignments(business_id,employee_id,branch_id,created_by)
 select p_business_id,employee,x,actor from unnest(coalesce(p_branch_ids,array[]::uuid[])) x
 where exists(select 1 from public.business_branches b where b.business_id=p_business_id and b.id=x and b.status='active');
 insert into public.business_invitations(business_id,email,role,invited_by,token_hash,expires_at)
 values(p_business_id,lower(trim(p_email)),legacy_role,actor,p_token_hash,now()+interval '7 days') returning id into invite;
 insert into public.business_activity_log(business_id,member_user_id,action_type,record_type,record_id,metadata)
 values(p_business_id,actor,'employee.invited','employee',employee,jsonb_build_object('email',lower(trim(p_email)),'role',p_role));
 return invite;
end $$;

create or replace function public.accept_business_employee_invitation(p_token_hash text,p_full_name text)
returns uuid language plpgsql security definer set search_path='' as $$
declare invitation public.business_invitations%rowtype; emp public.employee_profiles%rowtype; actor uuid; mapped_role text;
begin
 actor:=(select auth.uid());
 if actor is null then raise exception 'Sign in required'; end if;
    select i.* into invitation from public.business_invitations i join auth.users u on lower(u.email)=lower(i.email)
 where i.token_hash=p_token_hash and i.accepted_at is null and i.expires_at>now() and u.id=actor for update of i;
 if not found then raise exception 'Invitation invalid or expired'; end if;
 mapped_role:=case invitation.role when 'sales' then 'cashier' when 'manager' then 'manager' else 'staff' end;
 insert into public.business_members(business_id,user_id,role,active_branch_id)
 values(invitation.business_id,actor,invitation.role,(select id from public.business_branches where business_id=invitation.business_id and is_default))
 on conflict(business_id,user_id) do nothing;
 select * into emp from public.employee_profiles where business_id=invitation.business_id and lower(email)=lower(invitation.email) and user_id is null order by created_at desc limit 1 for update;
 if found then
   update public.employee_profiles set user_id=actor,role=mapped_role,status='active',full_name=coalesce(nullif(trim(p_full_name),''),full_name),updated_at=now() where id=emp.id;
   update public.business_invitations set accepted_at=now() where id=invitation.id;
   insert into public.business_activity_log(business_id,member_user_id,action_type,record_type,record_id,metadata) values(invitation.business_id,actor,'employee.invitation_accepted','employee',emp.id,'{}'::jsonb);
   return emp.id;
 end if;
 raise exception 'Employee invitation record not found';
end $$;

create or replace function public.deactivate_business_employee(p_business_id uuid,p_employee_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare target_user uuid;
begin
 if not public.has_business_permission(p_business_id,'employees.manage') then raise exception 'Not authorized'; end if;
 select user_id into target_user from public.employee_profiles where business_id=p_business_id and id=p_employee_id for update;
 if not found then raise exception 'Employee not found'; end if;
 if exists(select 1 from public.business_members where business_id=p_business_id and user_id=target_user and role='owner') then raise exception 'Owner access cannot be deactivated here'; end if;
 update public.employee_profiles set status='inactive',updated_at=now() where business_id=p_business_id and id=p_employee_id;
 delete from public.business_members where business_id=p_business_id and user_id=target_user;
 insert into public.business_activity_log(business_id,member_user_id,action_type,record_type,record_id,metadata) values(p_business_id,(select auth.uid()),'employee.deactivated','employee',p_employee_id,'{}'::jsonb);
end $$;

create or replace function public.create_branch_stock_transfer(p_business_id uuid,p_source_warehouse uuid,p_destination_warehouse uuid,p_notes text,p_items jsonb,p_request_key uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid; source_branch uuid; destination_branch uuid; transfer uuid; item jsonb; product uuid; batch uuid; qty numeric; current_qty numeric; unit_price numeric; tno text;
begin
 actor:=(select auth.uid());
 if not public.has_business_permission(p_business_id,'stock.adjust') then raise exception 'Not authorized'; end if;
 if p_request_key is null or jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Transfer items required'; end if;
 if exists(select 1 from public.branch_stock_transfers where business_id=p_business_id and request_key=p_request_key) then select id into transfer from public.branch_stock_transfers where business_id=p_business_id and request_key=p_request_key; return transfer; end if;
 select branch_id into source_branch from public.warehouses where business_id=p_business_id and id=p_source_warehouse and status='active';
 select branch_id into destination_branch from public.warehouses where business_id=p_business_id and id=p_destination_warehouse and status='active';
 if source_branch is null or destination_branch is null or source_branch=destination_branch then raise exception 'Select active warehouses in different branches'; end if;
 if not public.has_branch_access(p_business_id,source_branch) or not public.has_branch_access(p_business_id,destination_branch) then raise exception 'Not authorized for both branches'; end if;
 tno:='BT-'||to_char(now(),'YYYYMMDD')||'-'||lpad(nextval('public.branch_transfer_number_seq')::text,7,'0');
 insert into public.branch_stock_transfers(business_id,transfer_number,source_branch_id,destination_branch_id,source_warehouse_id,destination_warehouse_id,status,notes,request_key,created_by)
 values(p_business_id,tno,source_branch,destination_branch,p_source_warehouse,p_destination_warehouse,'draft',nullif(trim(p_notes),''),p_request_key,actor) returning id into transfer;
 for item in select value from jsonb_array_elements(p_items) loop
   product:=(item->>'product_id')::uuid; batch:=nullif(item->>'batch_id','')::uuid; qty:=(item->>'quantity')::numeric;
   if qty<=0 then raise exception 'Transfer quantity must be positive'; end if;
   perform 1 from public.products where business_id=p_business_id and id=product and archived_at is null for update;
   if not found then raise exception 'Product not found'; end if;
   if batch is not null and not exists(select 1 from public.product_batches where business_id=p_business_id and product_id=product and id=batch) then raise exception 'Batch does not belong to product'; end if;
   select coalesce(sum(quantity_delta),0) into current_qty from public.stock_movements where business_id=p_business_id and product_id=product and warehouse_id=p_source_warehouse and batch_id is not distinct from batch;
   if current_qty<qty then raise exception 'Insufficient source warehouse stock'; end if;
   select purchase_price into unit_price from public.products where business_id=p_business_id and id=product;
   insert into public.branch_stock_transfer_items(business_id,transfer_id,product_id,batch_id,quantity_sent,unit_cost) values(p_business_id,transfer,product,batch,qty,unit_price);
   insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key,branch_id)
   values(p_business_id,product,p_source_warehouse,batch,-qty,unit_price,'transfer_out','Branch transfer '||tno,actor,gen_random_uuid(),source_branch);
 end loop;
 update public.branch_stock_transfers set status='in_transit',submitted_at=now() where id=transfer;
 insert into public.business_activity_log(business_id,branch_id,member_user_id,action_type,record_type,record_id,metadata) values(p_business_id,source_branch,actor,'stock_transfer.submitted','branch_transfer',transfer,jsonb_build_object('transfer_number',tno,'destination_branch_id',destination_branch));
 return transfer;
end $$;

create or replace function public.receive_branch_stock_transfer(p_business_id uuid,p_transfer_id uuid,p_items jsonb,p_request_key uuid)
returns void language plpgsql security definer set search_path='' as $$
declare t public.branch_stock_transfers%rowtype; item jsonb; iid uuid; accepted numeric; rejected numeric; reason text; actor uuid; row_item public.branch_stock_transfer_items%rowtype; next_status text;
begin
 actor:=(select auth.uid());
 select * into t from public.branch_stock_transfers where business_id=p_business_id and id=p_transfer_id for update;
 if not found or not public.has_branch_access(p_business_id,t.destination_branch_id) or not public.has_business_permission(p_business_id,'stock.adjust') then raise exception 'Not authorized'; end if;
 if t.status not in ('in_transit','partially_received') then raise exception 'Transfer cannot be received'; end if;
 if exists(select 1 from public.branch_stock_transfer_events where business_id=p_business_id and request_key=p_request_key) then return; end if;
 for item in select value from jsonb_array_elements(p_items) loop
   iid:=(item->>'item_id')::uuid; accepted:=coalesce((item->>'accepted')::numeric,0); rejected:=coalesce((item->>'rejected')::numeric,0); reason:=nullif(trim(item->>'reason'),'');
   select * into row_item from public.branch_stock_transfer_items where business_id=p_business_id and transfer_id=p_transfer_id and id=iid for update;
   if not found or accepted<0 or rejected<0 or accepted+rejected<=0 or row_item.quantity_accepted+row_item.quantity_rejected+accepted+rejected>row_item.quantity_sent then raise exception 'Invalid receive quantities'; end if;
   if rejected>0 and reason is null then raise exception 'A reason is required for rejected quantity'; end if;
   insert into public.branch_stock_transfer_events(business_id,transfer_id,item_id,accepted_delta,rejected_delta,rejection_reason,request_key,processed_by) values(p_business_id,p_transfer_id,iid,accepted,rejected,reason,gen_random_uuid(),actor);
   update public.branch_stock_transfer_items set quantity_accepted=quantity_accepted+accepted,quantity_rejected=quantity_rejected+rejected where id=iid;
   if accepted>0 then insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key,branch_id)
     values(p_business_id,row_item.product_id,t.destination_warehouse_id,row_item.batch_id,accepted,row_item.unit_cost,'transfer_in','Accepted from transfer '||t.transfer_number,actor,gen_random_uuid(),t.destination_branch_id); end if;
   if rejected>0 then insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key,branch_id)
     values(p_business_id,row_item.product_id,t.source_warehouse_id,row_item.batch_id,rejected,row_item.unit_cost,'transfer_in','Rejected return from transfer '||t.transfer_number||': '||reason,actor,gen_random_uuid(),t.source_branch_id); end if;
 end loop;
 if exists(select 1 from public.branch_stock_transfer_items where business_id=p_business_id and transfer_id=p_transfer_id and quantity_accepted+quantity_rejected<quantity_sent) then next_status:='partially_received'; else next_status:='received'; end if;
 update public.branch_stock_transfers set status=next_status,completed_at=case when next_status='received' then now() else null end where id=p_transfer_id;
 insert into public.business_activity_log(business_id,branch_id,member_user_id,action_type,record_type,record_id,metadata) values(p_business_id,t.destination_branch_id,actor,'stock_transfer.received','branch_transfer',p_transfer_id,jsonb_build_object('status',next_status));
end $$;

create or replace function public.cancel_branch_stock_transfer(p_business_id uuid,p_transfer_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare t public.branch_stock_transfers%rowtype; i record; actor uuid;
begin
 actor:=(select auth.uid()); select * into t from public.branch_stock_transfers where business_id=p_business_id and id=p_transfer_id for update;
 if not found or t.created_by<>actor or not public.has_business_permission(p_business_id,'stock.adjust') then raise exception 'Not authorized'; end if;
 if t.status not in ('draft','in_transit') or exists(select 1 from public.branch_stock_transfer_items where business_id=p_business_id and transfer_id=p_transfer_id and quantity_accepted+quantity_rejected>0) then raise exception 'Transfer cannot be cancelled'; end if;
 for i in select * from public.branch_stock_transfer_items where business_id=p_business_id and transfer_id=p_transfer_id loop
   if t.status='in_transit' then insert into public.stock_movements(business_id,product_id,warehouse_id,batch_id,quantity_delta,unit_cost,reason,note,created_by,idempotency_key,branch_id)
     values(p_business_id,i.product_id,t.source_warehouse_id,i.batch_id,i.quantity_sent,i.unit_cost,'transfer_in','Cancelled transfer '||t.transfer_number,actor,gen_random_uuid(),t.source_branch_id); end if;
 end loop;
 update public.branch_stock_transfers set status='cancelled',cancelled_at=now() where id=p_transfer_id;
end $$;

create or replace function public.business_branch_stock(p_business_id uuid,p_branch_id uuid default null)
returns table(branch_id uuid,branch_name text,warehouse_id uuid,warehouse_name text,product_id uuid,product_name text,sku text,quantity numeric,estimated_value numeric)
language plpgsql stable security definer set search_path='' as $$
begin
 if not public.is_business_member(p_business_id) then raise exception 'Not authorized'; end if;
 return query select w.branch_id,b.name,w.id,w.name,p.id,p.name,p.sku,coalesce(sum(sm.quantity_delta),0)::numeric,
   coalesce(sum(sm.quantity_delta*coalesce(sm.unit_cost,p.purchase_price)),0)::numeric
 from public.warehouses w join public.business_branches b on b.business_id=w.business_id and b.id=w.branch_id
 join public.stock_movements sm on sm.business_id=w.business_id and sm.warehouse_id=w.id
 join public.products p on p.business_id=sm.business_id and p.id=sm.product_id
 where w.business_id=p_business_id and w.status='active' and (p_branch_id is null or w.branch_id=p_branch_id) and public.has_branch_access(p_business_id,w.branch_id)
 group by w.branch_id,b.name,w.id,w.name,p.id,p.name,p.sku order by b.name,w.name,p.name;
end $$;
revoke all on function public.create_business_branch(uuid,text,text,text,text,text,date,text),public.set_business_branch_status(uuid,uuid,text),public.create_business_warehouse(uuid,uuid,text,text,uuid,boolean,text,text),public.set_active_warehouse_status(uuid,uuid,text),public.create_employee_invitation(uuid,text,text,text,text,text,uuid[],text),public.accept_business_employee_invitation(text,text),public.deactivate_business_employee(uuid,uuid),public.create_branch_stock_transfer(uuid,uuid,uuid,text,jsonb,uuid),public.receive_branch_stock_transfer(uuid,uuid,jsonb,uuid),public.cancel_branch_stock_transfer(uuid,uuid),public.business_branch_stock(uuid,uuid) from public;
grant execute on function public.create_business_branch(uuid,text,text,text,text,text,date,text),public.set_business_branch_status(uuid,uuid,text),public.create_business_warehouse(uuid,uuid,text,text,uuid,boolean,text,text),public.set_active_warehouse_status(uuid,uuid,text),public.create_employee_invitation(uuid,text,text,text,text,text,uuid[],text),public.accept_business_employee_invitation(text,text),public.deactivate_business_employee(uuid,uuid),public.create_branch_stock_transfer(uuid,uuid,uuid,text,jsonb,uuid),public.receive_branch_stock_transfer(uuid,uuid,jsonb,uuid),public.cancel_branch_stock_transfer(uuid,uuid),public.business_branch_stock(uuid,uuid) to authenticated;

alter table public.business_branches enable row level security;
alter table public.employee_profiles enable row level security;
alter table public.employee_branch_assignments enable row level security;
alter table public.business_role_permissions enable row level security;
alter table public.business_activity_log enable row level security;
alter table public.branch_stock_transfers enable row level security;
alter table public.branch_stock_transfer_items enable row level security;
alter table public.branch_stock_transfer_events enable row level security;
create policy branches_member_read on public.business_branches for select to authenticated using(public.is_business_member(business_id) and public.has_branch_access(business_id,id));
create policy employee_profiles_manage on public.employee_profiles for select to authenticated using(public.has_business_permission(business_id,'employees.manage') or user_id=(select auth.uid()));
create policy employee_assignments_manage on public.employee_branch_assignments for select to authenticated using(public.has_business_permission(business_id,'employees.manage') or exists(select 1 from public.employee_profiles e where e.business_id=business_id and e.id=employee_id and e.user_id=(select auth.uid())));
create policy role_permissions_manage on public.business_role_permissions for select to authenticated using(public.has_business_role(business_id,array['owner','manager']));
create policy activity_log_read on public.business_activity_log for select to authenticated using(public.has_business_permission(business_id,'reports.view') and (branch_id is null or public.has_branch_access(business_id,branch_id)));
create policy branch_transfers_read on public.branch_stock_transfers for select to authenticated using(public.is_business_member(business_id) and (public.has_branch_access(business_id,source_branch_id) or public.has_branch_access(business_id,destination_branch_id)));
create policy branch_transfer_items_read on public.branch_stock_transfer_items for select to authenticated using(public.is_business_member(business_id) and exists(select 1 from public.branch_stock_transfers t where t.business_id=business_id and t.id=transfer_id and (public.has_branch_access(business_id,t.source_branch_id) or public.has_branch_access(business_id,t.destination_branch_id))));
create policy branch_transfer_events_read on public.branch_stock_transfer_events for select to authenticated using(public.is_business_member(business_id) and exists(select 1 from public.branch_stock_transfers t where t.business_id=business_id and t.id=transfer_id and (public.has_branch_access(business_id,t.source_branch_id) or public.has_branch_access(business_id,t.destination_branch_id))));
drop policy if exists "members read warehouses" on public.warehouses;
drop policy if exists "members read stock movements" on public.stock_movements;
create policy warehouses_branch_read on public.warehouses for select to authenticated using(public.is_business_member(business_id) and (branch_id is null or public.has_branch_access(business_id,branch_id)));
create policy stock_movements_branch_read on public.stock_movements for select to authenticated using(public.is_business_member(business_id) and (branch_id is null or public.has_branch_access(business_id,branch_id)));

-- Activity rows are append-only for authenticated users. Mutations are emitted only by
-- privileged functions/triggers; do not grant direct insert/update/delete.
revoke insert,update,delete on public.business_activity_log from authenticated;
grant select on public.business_activity_log to authenticated;
revoke insert,update,delete on public.branch_stock_transfers,public.branch_stock_transfer_items,public.branch_stock_transfer_events from authenticated;
grant select on public.branch_stock_transfers,public.branch_stock_transfer_items,public.branch_stock_transfer_events to authenticated;

create or replace function public.log_stock_movement_activity()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.business_activity_log(business_id,branch_id,member_user_id,action_type,record_type,record_id,metadata)
 values(new.business_id,new.branch_id,new.created_by,'stock.'||new.reason,'stock_movement',new.id,jsonb_build_object('product_id',new.product_id,'quantity_delta',new.quantity_delta,'warehouse_id',new.warehouse_id));
 return new;
end $$;
create trigger stock_movement_activity after insert on public.stock_movements for each row execute function public.log_stock_movement_activity();

-- Existing warehouse and movement policies are replaced above with branch-aware
-- read constraints. The owner/manager branch access helper preserves their access.
