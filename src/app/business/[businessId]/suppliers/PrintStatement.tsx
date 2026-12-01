'use client';
import {Printer} from 'lucide-react';
export default function PrintStatement(){return <button type="button" onClick={()=>window.print()} className="inline-flex items-center gap-2 rounded-lg border border-slate-200 bg-white px-3 py-2 text-xs font-semibold print:hidden"><Printer size={14}/>Print statement</button>}
