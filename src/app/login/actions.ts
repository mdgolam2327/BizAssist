'use server';
import { redirect } from 'next/navigation';
import { z } from 'zod';
import { createClient } from '@/lib/supabase/server';
import { emailSchema } from '@/lib/auth/validation';

const signInSchema=z.object({email:emailSchema,password:z.string().min(1).max(128)});
export async function signIn(formData:FormData) {
  const parsed=signInSchema.safeParse({email:formData.get('email'),password:formData.get('password')});
  if(!parsed.success)redirect('/login?error=credentials');
  let supabase;
  try { supabase=await createClient(); }
  catch(error) { if(error instanceof Error&&error.message.includes('Supabase is not configured'))redirect('/login?error=config'); throw error; }
  const {error}=await supabase.auth.signInWithPassword(parsed.data);
  if(error)redirect('/login?error=credentials');
  redirect('/');
}
