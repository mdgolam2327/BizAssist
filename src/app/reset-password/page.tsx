import { redirect } from 'next/navigation';
import { AuthFrame } from '@/components/auth/AuthFrame';
import PasswordInput from '@/components/auth/PasswordInput';
import { createClient } from '@/lib/supabase/server';
import { hasRecoverySession } from '@/lib/auth/recovery-session';
import { updatePassword } from './actions';
export default async function ResetPassword({searchParams}:{searchParams:Promise<{error?:string}>}){
  const params=await searchParams;
  try{const supabase=await createClient();const {data:{user}}=await supabase.auth.getUser();if(!user||!(await hasRecoverySession(user.id)))redirect('/login?error=recovery-required');}
  catch(error){if(error instanceof Error&&error.message.includes('NEXT_REDIRECT'))throw error;redirect('/login?error=recovery-required');}
  return <AuthFrame active="signin"><p className="m-0 text-xs font-bold uppercase tracking-widest text-[#168767]">Account recovery</p><h1 className="font-display mb-2 mt-2 text-3xl font-extrabold">Reset Password</h1><p className="mb-6 text-sm leading-6 text-slate-500">Choose a new password for your account.</p>{params.error==='validation'&&<p role="alert" className="mb-4 rounded-xl bg-red-50 p-3 text-sm text-red-700">Passwords must match and include at least 8 characters, one letter and one number.</p>}<form action={updatePassword} className="space-y-4"><PasswordInput name="password" label="New Password" autoComplete="new-password"/><PasswordInput name="confirmPassword" label="Confirm New Password" autoComplete="new-password"/><button className="w-full rounded-xl bg-[#168767] px-4 py-3 text-sm font-semibold text-white">Update Password</button></form></AuthFrame>;
}
