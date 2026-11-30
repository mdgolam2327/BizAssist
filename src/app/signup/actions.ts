'use server';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { createClient } from '@/lib/supabase/server';
import { emailSchema, normalizeIndianMobile, passwordSchema } from '@/lib/auth/validation';

const schema=z.object({fullName:z.string().trim().min(2).max(120),phone:z.string().trim().min(10).max(18),email:emailSchema,password:passwordSchema});
export async function signUp(formData:FormData) {
  const parsed=schema.safeParse({fullName:formData.get('fullName'),phone:formData.get('phone'),email:formData.get('email'),password:formData.get('password')});
  if(!parsed.success)redirect('/signup?error=validation');
  const phone=normalizeIndianMobile(parsed.data.phone);
  if(!phone)redirect('/signup?error=phone');
  let supabase;
  try { supabase=await createClient(); }
  catch(error) { if(error instanceof Error&&error.message.includes('Supabase is not configured'))redirect('/signup?error=config'); throw error; }
  const base=process.env.NEXT_PUBLIC_SITE_URL||'http://localhost:3000';
  const {error}=await supabase.auth.signUp({email:parsed.data.email,password:parsed.data.password,options:{emailRedirectTo:`${base}/auth/callback`,data:{full_name:parsed.data.fullName,phone}}});
  if(error){console.error('BizAssist sign up failed',{code:error.code,message:error.message});redirect('/signup?error=signup');}
  redirect('/login?message=verify');
}
