'use client';
export default function PrintButton(){return <button type="button" onClick={()=>window.print()} className="rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs font-semibold">Print invoice</button>}
