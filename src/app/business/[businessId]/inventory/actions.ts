'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { requireBusinessModule } from '@/lib/authz';
import { getIndustryExperience } from '@/lib/industry-experience';

const numberField=z.coerce.number().finite().nonnegative();
const units=['piece','box','kg','g','meter','liter','packet','set','bottle','serving'] as const;
const common=z.object({name:z.string().trim().min(1).max(160),sku:z.string().trim().min(1).max(80),barcode:z.string().trim().max(100),category:z.string().trim().max(80),brand:z.string().trim().max(100),unit:z.enum(units),purchasePrice:numberField,sellingPrice:numberField,minStock:numberField});
function formText(form:FormData,key:string){return String(form.get(key)??'').trim();}
function extractAttributes(form:FormData,type:string){
  const attrs:Record<string,string|number|boolean>={};
  for(const field of getIndustryExperience(type).fields){
    const value=field.type==='checkbox'?form.get(field.key)==='on':formText(form,field.key);
    if(field.required&&(value===false||value===''))return {error:`${field.label} is required.`};
    if(value!==''&&value!==false){if(field.type==='number'){const number=Number(value);if(!Number.isFinite(number)||number<0)return {error:`Enter a valid ${field.label.toLowerCase()}.`};attrs[field.key]=number;}else attrs[field.key]=value;}
    else if(field.type==='checkbox')attrs[field.key]=false;
  }
  return {attrs};
}
function invalid(businessId:string):never{redirect(`/business/${businessId}/inventory/new?error=invalid`);}

export async function createProduct(businessId:string,form:FormData){
  if(!z.string().uuid().safeParse(businessId).success)redirect('/');
  const values=common.safeParse({name:formText(form,'name'),sku:formText(form,'sku'),barcode:formText(form,'barcode'),category:formText(form,'category'),brand:formText(form,'brand'),unit:formText(form,'unit')||'piece',purchasePrice:formText(form,'purchasePrice')||'0',sellingPrice:formText(form,'sellingPrice')||'0',minStock:formText(form,'minStock')||'0'});
  const initialStock=numberField.safeParse(formText(form,'initialStock')||'0');
  if(!values.success||!initialStock.success)invalid(businessId);
  let auth;
  try{auth=await requireBusinessModule(businessId,'products',['owner','manager','inventory']);}catch{redirect(`/business/${businessId}/inventory?error=access`);}
  const {data:business}=await auth.supabase.from('businesses').select('business_type').eq('id',businessId).maybeSingle();
  if(!business)redirect('/');
  const attributeResult=extractAttributes(form,business.business_type);
  if('error' in attributeResult)redirect(`/business/${businessId}/inventory/new?error=industry`);
  const attrs=attributeResult.attrs;
  const batchNumber=formText(form,'batchNumber');const expiryDate=formText(form,'expiryDate');
  if(business.business_type==='pharmacy'&&initialStock.data>0&&(!batchNumber||!expiryDate))redirect(`/business/${businessId}/inventory/new?error=batch`);
  if((batchNumber&&!expiryDate)||(!batchNumber&&expiryDate))redirect(`/business/${businessId}/inventory/new?error=batch`);
  const {data,error}=await auth.supabase.rpc('create_business_product',{p_business_id:businessId,p_name:values.data.name,p_sku:values.data.sku,p_barcode:values.data.barcode||null,p_category:values.data.category||null,p_brand:values.data.brand||null,p_unit:values.data.unit,p_purchase_price:values.data.purchasePrice,p_selling_price:values.data.sellingPrice,p_min_stock:values.data.minStock,p_attributes:attrs,p_initial_stock:initialStock.data,p_batch_number:batchNumber||null,p_expiry_date:expiryDate||null,p_manufacturer:business.business_type==='pharmacy'?String(attrs.manufacturer||'')||null:null});
  if(error){console.error('Create product failed',{code:error.code,message:error.message});redirect(`/business/${businessId}/inventory/new?error=save`);}
  revalidatePath(`/business/${businessId}`);revalidatePath(`/business/${businessId}/inventory`);
  redirect(`/business/${businessId}/inventory/${data}`);
}

export async function updateProduct(businessId:string,productId:string,form:FormData){
  const productCheck=z.string().uuid().safeParse(productId);if(!productCheck.success)redirect(`/business/${businessId}/inventory`);
  const values=common.safeParse({name:formText(form,'name'),sku:formText(form,'sku'),barcode:formText(form,'barcode'),category:formText(form,'category'),brand:formText(form,'brand'),unit:formText(form,'unit')||'piece',purchasePrice:formText(form,'purchasePrice')||'0',sellingPrice:formText(form,'sellingPrice')||'0',minStock:formText(form,'minStock')||'0'});
  if(!values.success)invalid(businessId);
  let auth;try{auth=await requireBusinessModule(businessId,'products',['owner','manager','inventory']);}catch{redirect(`/business/${businessId}/inventory?error=access`);}
  const {data:business}=await auth.supabase.from('businesses').select('business_type').eq('id',businessId).maybeSingle();if(!business)redirect('/');
  const attributeResult=extractAttributes(form,business.business_type);if('error' in attributeResult)redirect(`/business/${businessId}/inventory/${productId}/edit?error=industry`);const attrs=attributeResult.attrs;
  const {error}=await auth.supabase.rpc('update_business_product',{p_business_id:businessId,p_product_id:productId,p_name:values.data.name,p_sku:values.data.sku,p_barcode:values.data.barcode||null,p_category:values.data.category||null,p_brand:values.data.brand||null,p_unit:values.data.unit,p_purchase_price:values.data.purchasePrice,p_selling_price:values.data.sellingPrice,p_min_stock:values.data.minStock,p_attributes:attrs});
  if(error){console.error('Update product failed',{code:error.code,message:error.message});redirect(`/business/${businessId}/inventory/${productId}/edit?error=save`);}
  revalidatePath(`/business/${businessId}/inventory`);revalidatePath(`/business/${businessId}/inventory/${productId}`);redirect(`/business/${businessId}/inventory/${productId}`);
}

export async function adjustStock(businessId:string,productId:string,form:FormData){
  const quantity=Number(formText(form,'quantityDelta'));const reason=formText(form,'reason');const note=formText(form,'note');const batchId=formText(form,'batchId')||null;
  const idempotencyKey=formText(form,'idempotencyKey');if(!z.string().uuid().safeParse(idempotencyKey).success)redirect(`/business/${businessId}/inventory/${productId}?error=adjustment`);
  if(!Number.isFinite(quantity)||quantity===0||!['adjustment','damage','return'].includes(reason))redirect(`/business/${businessId}/inventory/${productId}?error=adjustment`);
  let auth;try{auth=await requireBusinessModule(businessId,'inventory',['owner','manager','inventory']);}catch{redirect(`/business/${businessId}/inventory/${productId}?error=access`);}
  const {error}=await auth.supabase.rpc('adjust_business_stock',{p_business_id:businessId,p_product_id:productId,p_batch_id:batchId,p_quantity_delta:quantity,p_reason:reason,p_note:note||null,p_idempotency_key:idempotencyKey});
  if(error){console.error('Stock adjustment failed',{code:error.code,message:error.message});redirect(`/business/${businessId}/inventory/${productId}?error=adjustment`);}
  revalidatePath(`/business/${businessId}`);revalidatePath(`/business/${businessId}/inventory`);revalidatePath(`/business/${businessId}/inventory/${productId}`);redirect(`/business/${businessId}/inventory/${productId}`);
}
