'use server';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { createClient } from '@/lib/supabase/server';
import { clearRecoverySession, hasRecoverySession } from '@/lib/auth/recovery-session';
import { passwordSchema } from '@/lib/auth/validation';

const schema=z.object({password:passwordSchema,confirmPassword:z.string().min(8).max(128)}).refine(v=>v.password===v.confirmPassword,{path:['confirmPassword']});
export async function updatePassword(formData:FormData){
  const parsed=schema.safeParse({password:formData.get('password'),confirmPassword:formData.get('confirmPassword')});
  if(!parsed.success)redirect('/reset-password?error=validation');
  let supabase;
  try{supabase=await createClient();}catch{redirect('/login?error=verification');}
  const {data:{user}}=await supabase.auth.getUser();
  if(!user||!(await hasRecoverySession(user.id)))redirect('/login?error=recovery-required');
  const {error}=await supabase.auth.updateUser({password:parsed.data.password});
  if(error){console.error('Password update failed',{code:error.code,message:error.message});redirect('/login?error=verification');}
  await clearRecoverySession();
  await supabase.auth.signOut();
  redirect('/login?message=password-updated');
}
