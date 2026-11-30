import { notFound, redirect } from 'next/navigation';
import { createClient } from '@/lib/supabase/server';

export async function getBusinessContext(businessId:string){
  const supabase=await createClient();
  const {data:{user}}=await supabase.auth.getUser();
  if(!user)redirect('/login');
  const [{data:business,error},{data:member},{data:memberships},{data:modules}]=await Promise.all([
    supabase.from('businesses').select('id,name,business_type,owner_name,phone,address,gstin,currency,timezone,financial_year_start,inventory_enabled,billing_enabled').eq('id',businessId).maybeSingle(),
    supabase.from('business_members').select('role').eq('business_id',businessId).eq('user_id',user.id).maybeSingle(),
    supabase.from('business_members').select('business_id,businesses(id,name,business_type)').eq('user_id',user.id),
    supabase.from('business_modules').select('module_id,enabled,industry_modules(name,category)').eq('business_id',businessId),
  ]);
  if(error||!business||!member)notFound();
  const businesses=(memberships??[]).map(m=>{const related=m.businesses as unknown as {id:string;name:string;business_type:string}|{id:string;name:string;business_type:string}[]|null;const item=Array.isArray(related)?related[0]:related;return item?{...item,id:m.business_id}:null;}).filter((x):x is {id:string;name:string;business_type:string}=>Boolean(x));
  return {supabase,user,business,role:member.role as string,businesses,modules:modules??[],enabledModules:new Set((modules??[]).filter(m=>m.enabled).map(m=>m.module_id))};
}
