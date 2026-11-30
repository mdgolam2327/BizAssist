import type { ReactNode } from 'react';
import Link from 'next/link';

export function AuthFrame({ active, children }: { active: 'signin' | 'signup'; children: ReactNode }) {
  return <main className="onboard-bg grid min-h-screen place-items-center p-5"><div className="w-full max-w-md rounded-3xl border border-white bg-white p-8 shadow-[0_24px_80px_#163e3010]">
    <Link href="/" className="mb-7 flex items-center gap-3 no-underline"><span className="grid h-10 w-10 place-items-center rounded-xl bg-[#168767] font-bold text-white">b</span><span className="font-display text-lg font-extrabold text-ink">BizAssist</span></Link>
    <nav aria-label="Authentication" className="mb-7 flex gap-5 border-b border-slate-100 text-sm"><Link href="/login" aria-current={active==='signin'?'page':undefined} className={`-mb-px border-b-2 pb-3 no-underline ${active==='signin'?'border-[#168767] font-semibold text-[#168767]':'border-transparent text-slate-500'}`}>Sign In</Link><Link href="/signup" aria-current={active==='signup'?'page':undefined} className={`-mb-px border-b-2 pb-3 no-underline ${active==='signup'?'border-[#168767] font-semibold text-[#168767]':'border-transparent text-slate-500'}`}>Sign Up</Link></nav>
    {children}
  </div></main>;
}
