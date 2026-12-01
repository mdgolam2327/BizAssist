'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { requireBusinessModule } from '@/lib/authz';
import { getIndustryExperience } from '@/lib/industry-experience';
import { PRODUCT_IMAGE_BUCKET } from '@/lib/product-images';

const numberField=z.coerce.number().finite().nonnegative();
const units=['piece','box','kg','g','meter','liter','packet','set','bottle','serving'] as const;
const common=z.object({name:z.string().trim().min(1).max(160),sku:z.string().trim().min(1).max(80),barcode:z.string().trim().max(100),category:z.string().trim().max(80),brand:z.string().trim().max(100),unit:z.enum(units),purchasePrice:numberField,sellingPrice:numberField,minStock:numberField});
const MAX_IMAGE_BYTES=5*1024*1024;
const imageFormats={
  'image/jpeg':{extensions:['.jpg','.jpeg'],storageExtension:'jpg'},
  'image/png':{extensions:['.png'],storageExtension:'png'},
  'image/webp':{extensions:['.webp'],storageExtension:'webp'},
} as const;
function formText(form:FormData,key:string){return String(form.get(key)??'').trim();}
function imageRedirect(businessId:string,productId:string|undefined,error:string):never{redirect(productId?`/business/${businessId}/inventory/${productId}/edit?error=${error}`:`/business/${businessId}/inventory/new?error=${error}`);}
async function validateImage(value:FormDataEntryValue|null){
  if(value===null)return {file:null,pathExtension:null,error:null} as const;
  if(!(value instanceof File))return {file:null,pathExtension:null,error:'image-type'} as const;
  if(value.size===0&&value.name==='')return {file:null,pathExtension:null,error:null} as const;
  if(value.size>MAX_IMAGE_BYTES)return {file:null,pathExtension:null,error:'image-size'} as const;
  const format=imageFormats[value.type as keyof typeof imageFormats];
  const extension=value.name.slice(value.name.lastIndexOf('.')).toLowerCase();
  if(!format||!(format.extensions as readonly string[]).includes(extension))return {file:null,pathExtension:null,error:'image-type'} as const;
  const bytes=new Uint8Array(await value.slice(0,12).arrayBuffer());
  const isJpeg=value.type==='image/jpeg'&&bytes.length>=3&&bytes[0]===0xff&&bytes[1]===0xd8&&bytes[2]===0xff;
  const pngSignature=[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a];
  const isPng=value.type==='image/png'&&pngSignature.every((byte,index)=>bytes[index]===byte);
  const isWebp=value.type==='image/webp'&&bytes.length>=12&&String.fromCharCode(...bytes.slice(0,4))==='RIFF'&&String.fromCharCode(...bytes.slice(8,12))==='WEBP';
  if(!isJpeg&&!isPng&&!isWebp)return {file:null,pathExtension:null,error:'image-type'} as const;
  return {file:value,pathExtension:format.storageExtension,error:null} as const;
}
async function uploadProductImage(supabase:Awaited<ReturnType<typeof requireBusinessModule>>['supabase'],businessId:string,productId:string,file:File,extension:string){
  const path=`${businessId}/${productId}/${randomUUID()}.${extension}`;
  const {error}=await supabase.storage.from(PRODUCT_IMAGE_BUCKET).upload(path,file,{contentType:file.type,cacheControl:'3600',upsert:false});
  if(error){console.error('Product image upload failed',{code:error.name,message:error.message});return {path:null,error};}
  return {path,error:null};
}
async function removeProductImage(supabase:Awaited<ReturnType<typeof requireBusinessModule>>['supabase'],path:string){
  const {error}=await supabase.storage.from(PRODUCT_IMAGE_BUCKET).remove([path]);
  if(error)console.error('Product image cleanup failed',{code:error.name,message:error.message});
  return !error;
}
function belongsToProduct(path:string,businessId:string,productId:string){return path.startsWith(`${businessId}/${productId}/`);}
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
  const image=await validateImage(form.get('productImage'));if(image.error)imageRedirect(businessId,undefined,image.error);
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
  const productId=image.file?randomUUID():null;
  let imagePath:string|null=null;
  if(image.file&&productId){
    const uploaded=await uploadProductImage(auth.supabase,businessId,productId,image.file,image.pathExtension);
    if(uploaded.error||!uploaded.path)imageRedirect(businessId,undefined,'image-upload');
    imagePath=uploaded.path;
  }
  const productArgs={p_business_id:businessId,p_name:values.data.name,p_sku:values.data.sku,p_barcode:values.data.barcode||null,p_category:values.data.category||null,p_brand:values.data.brand||null,p_unit:values.data.unit,p_purchase_price:values.data.purchasePrice,p_selling_price:values.data.sellingPrice,p_min_stock:values.data.minStock,p_attributes:attrs,p_initial_stock:initialStock.data,p_batch_number:batchNumber||null,p_expiry_date:expiryDate||null,p_manufacturer:business.business_type==='pharmacy'?String(attrs.manufacturer||'')||null:null};
  const {data,error}=imagePath&&productId
    ?await auth.supabase.rpc('create_business_product_with_image',{...productArgs,p_product_id:productId,p_image_path:imagePath})
    :await auth.supabase.rpc('create_business_product',productArgs);
  if(error){
    console.error('Create product failed',{code:error.code,message:error.message});
    const cleanupFailed=Boolean(imagePath&&!(await removeProductImage(auth.supabase,imagePath)));
    redirect(`/business/${businessId}/inventory/new?error=${cleanupFailed?'image-cleanup':'save'}`);
  }
  const {error:alertError}=await auth.supabase.rpc('refresh_product_low_stock',{p_business_id:businessId,p_product_id:data});
  if(alertError)console.error('Initial low-stock alert check failed',{code:alertError.code,message:alertError.message});
  revalidatePath(`/business/${businessId}`);revalidatePath(`/business/${businessId}/inventory`);
  redirect(`/business/${businessId}/inventory/${data}`);
}

export async function updateProduct(businessId:string,productId:string,form:FormData){
  const productCheck=z.string().uuid().safeParse(productId);if(!productCheck.success||!z.string().uuid().safeParse(businessId).success)redirect(`/business/${businessId}/inventory`);
  const image=await validateImage(form.get('productImage'));if(image.error)imageRedirect(businessId,productId,image.error);
  const removeImage=formText(form,'removeImage')==='true';
  const values=common.safeParse({name:formText(form,'name'),sku:formText(form,'sku'),barcode:formText(form,'barcode'),category:formText(form,'category'),brand:formText(form,'brand'),unit:formText(form,'unit')||'piece',purchasePrice:formText(form,'purchasePrice')||'0',sellingPrice:formText(form,'sellingPrice')||'0',minStock:formText(form,'minStock')||'0'});
  if(!values.success)invalid(businessId);
  let auth;try{auth=await requireBusinessModule(businessId,'products',['owner','manager','inventory']);}catch{redirect(`/business/${businessId}/inventory?error=access`);}
  const {data:business}=await auth.supabase.from('businesses').select('business_type').eq('id',businessId).maybeSingle();if(!business)redirect('/');
  const attributeResult=extractAttributes(form,business.business_type);if('error' in attributeResult)redirect(`/business/${businessId}/inventory/${productId}/edit?error=industry`);const attrs=attributeResult.attrs;
  let newPath:string|null=null;
  if(image.file){
    const uploaded=await uploadProductImage(auth.supabase,businessId,productId,image.file,image.pathExtension);
    if(uploaded.error||!uploaded.path)imageRedirect(businessId,productId,'image-upload');
    newPath=uploaded.path;
  }
  const fields={p_business_id:businessId,p_product_id:productId,p_name:values.data.name,p_sku:values.data.sku,p_barcode:values.data.barcode||null,p_category:values.data.category||null,p_brand:values.data.brand||null,p_unit:values.data.unit,p_purchase_price:values.data.purchasePrice,p_selling_price:values.data.sellingPrice,p_min_stock:values.data.minStock,p_attributes:attrs};
  let previousImagePath:string|null=null;
  let error;
  if(newPath||removeImage){
    const result=await auth.supabase.rpc('update_business_product_with_image',{...fields,p_image_path:newPath});
    error=result.error;previousImagePath=result.data;
    if(error&&newPath){const cleanupFailed=!(await removeProductImage(auth.supabase,newPath));if(cleanupFailed)imageRedirect(businessId,productId,'image-cleanup');}
  }else{
    const result=await auth.supabase.rpc('update_business_product',fields);
    error=result.error;
  }
  if(error){console.error('Update product failed',{code:error.code,message:error.message});imageRedirect(businessId,productId,'save');}
  const oldImageCleanupFailed=Boolean(previousImagePath&&previousImagePath!==newPath&&belongsToProduct(previousImagePath,businessId,productId)&&!(await removeProductImage(auth.supabase,previousImagePath)));
  revalidatePath(`/business/${businessId}/inventory`);revalidatePath(`/business/${businessId}/inventory/${productId}`);redirect(`/business/${businessId}/inventory/${productId}${oldImageCleanupFailed?'?imageCleanup=1':''}`);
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
