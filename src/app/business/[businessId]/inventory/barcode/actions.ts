'use server';

import { z } from 'zod';
import { requireBusinessModule } from '@/lib/authz';

const uuidSchema=z.string().uuid();
const codeSchema=z.string().trim().min(1).max(128);
const QR_PREFIX='bizassist:product:';

export async function findProductByCode(businessId:string,rawCode:unknown){
  if(!uuidSchema.safeParse(businessId).success)return {error:'not-found' as const};
  const parsed=codeSchema.safeParse(rawCode);
  if(!parsed.success)return {error:'invalid' as const};
  let auth;
  try{
    auth=await requireBusinessModule(businessId,'barcode');
    const productAccess=await auth.supabase.from('business_modules').select('enabled').eq('business_id',businessId).eq('module_id','products').maybeSingle();
    if(!productAccess.data?.enabled)return {error:'unavailable' as const};
  }catch{return {error:'access' as const};}

  let query=auth.supabase.from('product_inventory').select('id,name,sku,barcode').eq('business_id',businessId);
  if(parsed.data.startsWith(QR_PREFIX)){
    const productId=uuidSchema.safeParse(parsed.data.slice(QR_PREFIX.length));
    if(!productId.success)return {error:'not-found' as const};
    query=query.eq('id',productId.data);
  }else{
    query=query.eq('barcode',parsed.data);
  }
  const {data,error}=await query.maybeSingle();
  if(error){console.error('Business product code lookup failed',{code:error.code,message:error.message});return {error:'lookup' as const};}
  return data?{product:data}:{error:'not-found' as const};
}
