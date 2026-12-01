'use server';

import { revalidatePath } from 'next/cache';
import { z } from 'zod';
import { requireBusinessModule } from '@/lib/authz';

const uuid=z.string().uuid();
const key=z.string().uuid();
const optionalEmail=z.string().trim().max(254).refine(value=>!value||z.string().email().safeParse(value).success);
function invalidate(id:string,saleId?:string){revalidatePath(`/business/${id}/sales`);revalidatePath(`/business/${id}/sales/pos`);revalidatePath(`/business/${id}/customers`);revalidatePath(`/business/${id}/inventory`);if(saleId)revalidatePath(`/business/${id}/sales/${saleId}`);}
function message(error:{message:string;code?:string}){
  console.error('POS operation failed',{code:error.code,message:error.message});
  const known=['Insufficient stock','discount','Discount','Customer','loyalty','payment','Payment','tax rate','Tax rate','Invoice not found','Return quantity','return quantity','exceeds'];
  return known.some(s=>error.message.includes(s))?error.message:'The request could not be completed. Check your access, settings, and submitted values.';
}

export async function createCustomerAction(businessId:string,input:{name:string;phone:string;email:string;address:string}){
  if(!uuid.safeParse(businessId).success)return {error:'Invalid business.'};
  const p=z.object({name:z.string().trim().min(1).max(160),phone:z.string().max(32),email:optionalEmail,address:z.string().max(500)}).safeParse(input);
  if(!p.success)return {error:'Check the customer details.'};
  let auth;try{auth=await requireBusinessModule(businessId,'customers',['owner','manager','sales']);}catch{return {error:'You do not have permission to create customers.'};}
  const {data,error}=await auth.supabase.rpc('create_business_customer',{p_business_id:businessId,p_name:p.data.name,p_phone:p.data.phone,p_email:p.data.email,p_address:p.data.address});
  if(error)return {error:message(error)};invalidate(businessId);return {success:true,id:data as string};
}

const checkoutSchema=z.object({requestKey:key,customerId:uuid.nullable(),newCustomer:z.object({name:z.string().trim().min(1).max(160),phone:z.string().max(32),email:optionalEmail,address:z.string().max(500)}).nullable(),lines:z.array(z.object({product_id:uuid,batch_id:uuid.nullable(),quantity:z.number().positive().max(99999999999.999),discount_type:z.enum(['none','percent','fixed']),discount_value:z.number().nonnegative().max(999999999999)})).min(1).max(100),invoiceDiscountType:z.enum(['none','percent','fixed']),invoiceDiscountValue:z.number().nonnegative().max(999999999999),taxRateIds:z.array(uuid).max(30),redeemPoints:z.number().int().nonnegative().max(2147483647),payments:z.array(z.object({method:z.enum(['cash','card','upi','bank_transfer','other']),method_label:z.string().max(80),amount:z.number().positive().max(999999999999),reference:z.string().max(160)})).max(10)});
export async function checkoutAction(businessId:string,input:unknown){
  if(!uuid.safeParse(businessId).success)return {error:'Invalid business.'};const p=checkoutSchema.safeParse(input);if(!p.success)return {error:'Check cart quantities, discounts, and payment details.'};
  let auth;try{auth=await requireBusinessModule(businessId,'point_of_sale',['owner','manager','sales']);}catch{return {error:'You do not have permission to use point of sale.'};}
  const {data,error}=await auth.supabase.rpc('checkout_business_sale',{p_business_id:businessId,p_request_key:p.data.requestKey,p_customer_id:p.data.customerId,p_new_customer:p.data.newCustomer,p_lines:p.data.lines,p_invoice_discount_type:p.data.invoiceDiscountType,p_invoice_discount_value:p.data.invoiceDiscountValue,p_tax_rate_ids:p.data.taxRateIds,p_redeem_points:p.data.redeemPoints,p_payments:p.data.payments});
  if(error)return {error:message(error)};const saleId=data as string;invalidate(businessId,saleId);return {success:true,saleId};
}

export async function recordPaymentAction(businessId:string,saleId:string,input:{requestKey:string;method:string;methodLabel:string;amount:number;reference:string}){
  if(!uuid.safeParse(businessId).success||!uuid.safeParse(saleId).success)return {error:'Invalid invoice.'};const p=z.object({requestKey:key,method:z.enum(['cash','card','upi','bank_transfer','other']),methodLabel:z.string().max(80),amount:z.number().positive().max(999999999999),reference:z.string().max(160)}).safeParse(input);if(!p.success)return {error:'Check the payment details.'};
  let auth;try{auth=await requireBusinessModule(businessId,'sales',['owner','manager','sales']);}catch{return {error:'You do not have permission to record payments.'};}
  const {error}=await auth.supabase.rpc('record_sale_payment',{p_business_id:businessId,p_sale_id:saleId,p_request_key:p.data.requestKey,p_method:p.data.method,p_method_label:p.data.methodLabel,p_amount:p.data.amount,p_reference:p.data.reference});if(error)return {error:message(error)};invalidate(businessId,saleId);return {success:true};
}

export async function returnSaleAction(businessId:string,saleId:string,input:{requestKey:string;items:unknown;method:string;methodLabel:string;reference:string}){
  if(!uuid.safeParse(businessId).success||!uuid.safeParse(saleId).success)return {error:'Invalid invoice.'};const p=z.object({requestKey:key,items:z.array(z.object({sale_item_id:uuid,quantity:z.number().positive().max(99999999999.999),restock:z.boolean(),reason:z.string().trim().min(2).max(500)})).min(1).max(100),method:z.enum(['cash','card','upi','bank_transfer','other']),methodLabel:z.string().max(80),reference:z.string().max(160)}).safeParse(input);if(!p.success)return {error:'Check return quantities and reasons.'};
  let auth;try{auth=await requireBusinessModule(businessId,'sales',['owner','manager','sales']);}catch{return {error:'You do not have permission to process returns.'};}
  const {error}=await auth.supabase.rpc('return_business_sale',{p_business_id:businessId,p_sale_id:saleId,p_request_key:p.data.requestKey,p_items:p.data.items,p_refund_method:p.data.method,p_refund_method_label:p.data.methodLabel,p_refund_reference:p.data.reference});if(error)return {error:message(error)};invalidate(businessId,saleId);return {success:true};
}

export async function savePosSettingsAction(businessId:string,input:{maxDiscount:number;discountRoles:string[];earnPerCurrency:number;currencyPerPoint:number;redeemRoles:string[]}){
  if(!uuid.safeParse(businessId).success)return {error:'Invalid business.'};const p=z.object({maxDiscount:z.number().min(0).max(100),discountRoles:z.array(z.enum(['owner','manager','accountant','sales','inventory','delivery'])),earnPerCurrency:z.number().min(0).max(1000),currencyPerPoint:z.number().min(0).max(1000),redeemRoles:z.array(z.enum(['owner','manager','accountant','sales','inventory','delivery']))}).safeParse(input);if(!p.success)return {error:'Check POS settings.'};
  let auth;try{auth=await requireBusinessModule(businessId,'point_of_sale',['owner','manager']);}catch{return {error:'Only an owner or manager can change POS settings.'};}
  const {error}=await auth.supabase.rpc('save_business_pos_settings',{p_business_id:businessId,p_max_discount_percent:p.data.maxDiscount,p_discount_roles:p.data.discountRoles,p_earn_per_currency:p.data.earnPerCurrency,p_currency_per_point:p.data.currencyPerPoint,p_redeem_roles:p.data.redeemRoles});if(error)return {error:message(error)};invalidate(businessId);return {success:true};
}
export async function saveTaxRateAction(businessId:string,input:{id:string|null;name:string;rate:number;active:boolean}){
  if(!uuid.safeParse(businessId).success)return {error:'Invalid business.'};const p=z.object({id:uuid.nullable(),name:z.string().trim().min(1).max(80),rate:z.number().min(0).max(100),active:z.boolean()}).safeParse(input);if(!p.success)return {error:'Check tax rate details.'};let auth;try{auth=await requireBusinessModule(businessId,'point_of_sale',['owner','manager']);}catch{return {error:'Only an owner or manager can manage tax rates.'};}
  const {error}=await auth.supabase.rpc('save_business_tax_rate',{p_business_id:businessId,p_rate_id:p.data.id,p_name:p.data.name,p_rate_percent:p.data.rate,p_active:p.data.active});if(error)return {error:message(error)};invalidate(businessId);return {success:true};
}
