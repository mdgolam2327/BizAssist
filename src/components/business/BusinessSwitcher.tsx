'use client';
import { useRouter } from 'next/navigation';
type BusinessOption={id:string;name:string;business_type:string};
export default function BusinessSwitcher({businesses,currentId}:{businesses:BusinessOption[];currentId:string}){const router=useRouter();return <select aria-label="Switch business" value={currentId} onChange={e=>router.push(`/business/${e.target.value}`)} className="max-w-[min(48vw,260px)] truncate rounded-lg border border-slate-200 bg-white px-3 py-2 text-sm font-semibold text-ink outline-none focus:border-[#168767]">{businesses.map(b=><option key={b.id} value={b.id}>{b.name}</option>)}</select>}
