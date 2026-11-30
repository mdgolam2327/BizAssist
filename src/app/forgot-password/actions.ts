'use server';
import { z } from 'zod';
import { createClient } from '@/lib/supabase/server';
import { emailSchema, normalizeIndianMobile } from '@/lib/auth/validation';
import { grantRecoverySession } from '@/lib/auth/recovery-session';
import { redirect } from 'next/navigation';

export async function requestEmailRecovery(input:unknown) {
  const parsed=z.object({email:emailSchema}).safeParse(input);
  if(!parsed.success)return {error:'Enter a valid email address.'};
  let supabase;
  try{supabase=await createClient();}catch{return {error:'Supabase is not configured. Check the local environment settings.'};}
  const redirectTo=`${process.env.NEXT_PUBLIC_SITE_URL||'http://localhost:3000'}/auth/recovery-callback`;
  const {error}=await supabase.auth.resetPasswordForEmail(parsed.data.email,{redirectTo});
  if(error)console.error('Email password recovery request failed',{code:error.code,message:error.message});
  // The same response is returned for unknown addresses and provider errors to avoid account enumeration.
  return {sent:true};
}

export async function requestPhoneRecovery(input:unknown) {
  const parsed=z.object({phone:z.string().min(1).max(30)}).safeParse(input);
  const phone=parsed.success?normalizeIndianMobile(parsed.data.phone):null;
  if(!phone)return {error:'Enter a valid Indian mobile number.'};
  let supabase;
  try{supabase=await createClient();}catch{return {error:'Supabase is not configured. Check the local environment settings.'};}
  const {error}=await supabase.auth.signInWithOtp({phone,options:{shouldCreateUser:false}});
  if(error){
    console.error('SMS password recovery request failed',{code:error.code,message:error.message});
    const detail=error.message.toLowerCase();
    if(detail.includes('provider')||detail.includes('sms')||detail.includes('phone auth')||detail.includes('not configured')||detail.includes('not enabled'))return {error:'SMS recovery is unavailable because Supabase Phone Auth or an SMS provider is not configured. Use email recovery instead.'};
  }
  return {sent:true,phone};
}

export async function verifyPhoneRecovery(input:unknown) {
  const parsed=z.object({phone:z.string().min(1).max(30),token:z.string().regex(/^\d{6}$/)}).safeParse(input);
  const phone=parsed.success?normalizeIndianMobile(parsed.data.phone):null;
  if(!parsed.success||!phone)return {error:'Enter the six-digit code sent to the verified phone.'};
  let supabase;
  try{supabase=await createClient();}catch{return {error:'Supabase is not configured. Check the local environment settings.'};}
  const {data,error}=await supabase.auth.verifyOtp({phone,token:parsed.data.token,type:'sms'});
  if(error||!data.user){
    if(error)console.error('SMS password recovery verification failed',{code:error.code,message:error.message});
    return {error:'That code is invalid or expired. Request a new code and try again.'};
  }
  try{await grantRecoverySession(data.user.id);}catch(error){console.error('Could not establish recovery session',error);return {error:'Password recovery is not fully configured on this server.'};}
  redirect('/reset-password');
}
