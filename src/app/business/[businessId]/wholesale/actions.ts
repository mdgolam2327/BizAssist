'use server';

import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { requireBusinessModule } from '@/lib/authz';

const uuid=z.string().uuid();
const lineSchema=z.object({product_id:uuid,seller_batch_id:uuid.nullable(),quantity:z.number().positive().max(99999999999.999),unit_price:z.number().nonnegative().max(999999999999.99)});
const processingSchema=z.array(z.object({item_id:uuid,accepted_quantity:z.number().nonnegative(),rejected_quantity:z.number().nonnegative(),buyer_product_id:uuid.nullable(),rejection_reason:z.string().max(500)})).min(1).max(100);

export async function createWholesaleTransfer(businessId:string,_form:FormData){
  if(!uuid.safeParse(businessId).success)redirect('/');
  let auth;try{auth=await requireBusinessModule(businessId,'wholesale_transfers',['owner','manager','sales','inventory']);}catch{redirect(`/business/${businessId}/wholesale?error=access`);}
  const buyerId=String(_form.get('buyerBusinessId')??'');
  const requestKey=String(_form.get('requestKey')??'');
  let submittedItems:unknown;try{submittedItems=JSON.parse(String(_form.get('items')??'[]'));}catch{redirect(`/business/${businessId}/wholesale/new?error=invalid`);}
  const parsedLines=z.array(lineSchema).min(1).max(100).safeParse(submittedItems);
  if(!uuid.safeParse(buyerId).success||!uuid.safeParse(requestKey).success||!parsedLines.success)redirect(`/business/${businessId}/wholesale/new?error=invalid`);
  const {data:transferId,error}=await auth.supabase.rpc('create_wholesale_transfer',{p_seller_business_id:businessId,p_buyer_business_id:buyerId,p_request_key:requestKey,p_items:parsedLines.data});
  if(error){console.error('Create wholesale transfer failed',{code:error.code,message:error.message});redirect(`/business/${businessId}/wholesale/new?error=save`);}
  revalidatePath(`/business/${businessId}/wholesale`);revalidatePath(`/business/${buyerId}/wholesale`);revalidatePath(`/business/${businessId}/inventory`);
  redirect(`/business/${businessId}/wholesale/${transferId}`);
}

export async function processWholesaleTransfer(businessId:string,transferId:string,requestKey:string,items:unknown){
  if(!uuid.safeParse(businessId).success||!uuid.safeParse(transferId).success||!uuid.safeParse(requestKey).success)return {error:'Invalid invoice.'};
  const parsed=processingSchema.safeParse(items);if(!parsed.success)return {error:'Check the quantities and product selections.'};
  let auth;try{auth=await requireBusinessModule(businessId,'wholesale_transfers',['owner','manager','inventory']);}catch{return {error:'You do not have permission to process this invoice.'};}
  const {data,error}=await auth.supabase.rpc('process_wholesale_transfer_items',{p_transfer_id:transferId,p_request_key:requestKey,p_items:parsed.data});
  if(error){console.error('Process wholesale transfer failed',{code:error.code,message:error.message});return {error:error.message.includes('remaining')?'Those quantities exceed the remaining amount. Refresh the invoice and try again.':'The invoice could not be processed. Check access, product selection, and quantities.'};}
  revalidatePath(`/business/${businessId}/wholesale`);revalidatePath(`/business/${businessId}/wholesale/${transferId}`);revalidatePath(`/business/${businessId}/inventory`);
  return {success:true,status:(data as {status?:string}|null)?.status};
}

export async function cancelWholesaleTransfer(businessId:string,transferId:string){
  if(!uuid.safeParse(businessId).success||!uuid.safeParse(transferId).success)return {error:'Invalid invoice.'};
  let auth;try{auth=await requireBusinessModule(businessId,'wholesale_transfers',['owner','manager']);}catch{return {error:'Only the seller’s owner or manager can cancel an invoice.'};}
  const {error}=await auth.supabase.rpc('cancel_wholesale_transfer',{p_transfer_id:transferId});
  if(error){console.error('Cancel wholesale transfer failed',{code:error.code,message:error.message});return {error:'This invoice cannot be cancelled. Only unprocessed pending invoices can be cancelled.'};}
  revalidatePath(`/business/${businessId}/wholesale`);revalidatePath(`/business/${businessId}/wholesale/${transferId}`);
  return {success:true};
}

export async function requestWholesalePartner(businessId:string,buyerBusinessId:string){
  if(!uuid.safeParse(businessId).success||!uuid.safeParse(buyerBusinessId).success)return {error:'Enter a valid business ID.'};
  let auth;try{auth=await requireBusinessModule(businessId,'wholesale_transfers',['owner','manager']);}catch{return {error:'Only a seller owner or manager can invite a business.'};}
  const {error}=await auth.supabase.rpc('request_wholesale_business_link',{p_seller_business_id:businessId,p_buyer_business_id:buyerBusinessId});
  if(error){console.error('Wholesale partner request failed',{code:error.code,message:error.message});return {error:'Could not send the request. Check the business ID and wholesale module settings.'};}
  revalidatePath(`/business/${businessId}/wholesale`);return {success:true};
}

export async function respondWholesalePartner(businessId:string,linkId:string,accept:boolean){
  if(!uuid.safeParse(businessId).success||!uuid.safeParse(linkId).success)return {error:'Invalid business request.'};
  let auth;try{auth=await requireBusinessModule(businessId,'wholesale_transfers',['owner','manager']);}catch{return {error:'Only the buyer owner or manager can respond.'};}
  const {error}=await auth.supabase.rpc('respond_wholesale_business_link',{p_link_id:linkId,p_accept:accept});
  if(error){console.error('Wholesale partner response failed',{code:error.code,message:error.message});return {error:'This request could not be updated. It may already have been answered.'};}
  revalidatePath(`/business/${businessId}/wholesale`);return {success:true};
}
