'use client';

import { useState, useTransition } from 'react';
import { useRouter } from 'next/navigation';
import { setActiveBranch } from '@/app/business/actions-branches';

type Branch={id:string;name:string;status:string};
export default function BranchSwitcher({businessId,branches,currentId}:{businessId:string;branches:Branch[];currentId:string|null}){
 const [pending,start]=useTransition();const [error,setError]=useState('');const router=useRouter();
 if(branches.length===0)return null;
 return <div className="flex items-center gap-2"><span className="hidden text-xs text-slate-400 sm:inline">Branch</span><select aria-label="Active branch" value={currentId??''} disabled={pending} onChange={e=>{setError('');start(async()=>{const result=await setActiveBranch({businessId,branchId:e.target.value});if(result.error)setError(result.error);else router.refresh();});}} className="max-w-40 rounded-lg border border-slate-200 bg-white px-2 py-1.5 text-xs font-semibold text-slate-700">{branches.filter(b=>b.status==='active').map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select>{error&&<span role="alert" className="sr-only">{error}</span>}</div>;
}
