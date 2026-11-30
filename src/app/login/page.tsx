import { AuthFrame } from '@/components/auth/AuthFrame';
import PasswordInput from '@/components/auth/PasswordInput';
import Link from 'next/link';
import { signIn } from './actions';

export default async function Login({searchParams}:{searchParams:Promise<{error?:string;message?:string}>}) {
  const params=await searchParams;
  return <AuthFrame active="signin"><p className="m-0 text-xs font-bold uppercase tracking-widest text-[#168767]">Your business, in sync</p><h1 className="font-display mb-2 mt-2 text-3xl font-extrabold">Welcome to BizAssist</h1><p className="mb-6 text-sm text-slate-500">Sign in to your account.</p>
    {params.message==='verify'&&<p className="mb-4 rounded-xl bg-emerald-50 p-3 text-sm text-emerald-800">Check your inbox to verify your email. After verification, sign in to continue.</p>}
    {params.message==='password-updated'&&<p className="mb-4 rounded-xl bg-emerald-50 p-3 text-sm text-emerald-800">Your password was updated. Sign in with your new password.</p>}
    {params.error&&<p role="alert" className="mb-4 rounded-xl bg-red-50 p-3 text-sm text-red-700">{params.error==='config'?'Supabase is not configured. Check your local environment settings.':params.error==='verification'?'The verification link has expired or is invalid. Request a new recovery link.':params.error==='recovery-config'?'Password recovery is not fully configured. Contact your administrator.':params.error==='signup'?'We could not create your account. Check your details and try again.':params.error==='recovery-required'?'Open the password recovery link or verify its code before resetting your password.':'Email or password was not accepted.'}</p>}
    <form action={signIn} className="space-y-4"><label className="block text-sm font-semibold">Email Address<input name="email" type="email" required maxLength={254} autoComplete="email" className="mt-2 block w-full rounded-xl border border-slate-200 px-4 py-3 text-sm font-normal outline-none focus:border-[#168767]" placeholder="you@business.com"/></label><div><PasswordInput name="password" label="Password" autoComplete="current-password"/><div className="mt-2 text-right"><Link href="/forgot-password" className="text-sm font-medium text-[#168767] no-underline hover:underline">Forgot Password?</Link></div></div><div className="grid grid-cols-2 gap-3"><button className="rounded-xl border border-slate-200 px-4 py-3 text-sm font-semibold">Sign In</button><Link href="/signup" className="rounded-xl bg-[#168767] px-4 py-3 text-center text-sm font-semibold text-white no-underline">Create account</Link></div></form>
  </AuthFrame>;
}
