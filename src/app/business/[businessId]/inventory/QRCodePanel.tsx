'use client';

import Image from 'next/image';
import { Download, Printer } from 'lucide-react';
import { useEffect, useState } from 'react';

export default function QRCodePanel({productId,productName,sku}:{productId:string;productName:string;sku:string}){
  const [dataUrl,setDataUrl]=useState<string|null>(null);
  const [error,setError]=useState(false);
  const [printError,setPrintError]=useState(false);
  useEffect(()=>{
    let active=true;
    import('qrcode').then(({default:QRCode})=>QRCode.toDataURL(`bizassist:product:${productId}`,{errorCorrectionLevel:'M',margin:2,width:320}))
      .then(url=>{if(active)setDataUrl(url);})
      .catch(()=>{if(active)setError(true);});
    return()=>{active=false;};
  },[productId]);

  function printCode(){
    if(!dataUrl)return;
    const printWindow=window.open('','_blank','width=460,height=560');
    if(!printWindow){setPrintError(true);return;}
    const heading=printWindow.document.createElement('h1');heading.textContent=productName;heading.style.cssText='font:600 18px Arial,sans-serif;text-align:center;margin:12px 0 4px';
    const detail=printWindow.document.createElement('p');detail.textContent=`SKU ${sku}`;detail.style.cssText='font:14px Arial,sans-serif;text-align:center;margin:0 0 12px';
    const image=printWindow.document.createElement('img');image.alt='BizAssist product QR code';image.width=320;image.height=320;image.style.cssText='display:block;margin:0 auto;max-width:90vw';
    printWindow.document.title='BizAssist product QR code';printWindow.document.body.replaceChildren(heading,detail,image);
    image.onload=()=>{setPrintError(false);printWindow.focus();printWindow.print();};image.onerror=()=>setPrintError(true);image.src=dataUrl;
  }

  const filename=`${productName.trim().replace(/[^a-z0-9-_]+/gi,'-').replace(/^-|-$/g,'')||'product'}-qr.png`;
  return <section className="mt-5 rounded-2xl border border-slate-100 bg-white p-6"><div><h2 className="mb-1 text-sm font-bold">Product QR code</h2><p className="mb-4 text-xs text-slate-500">Contains only this product’s stable identifier. Scanning it looks up the product in the current business.</p></div>{!dataUrl&&!error&&<p role="status" className="text-sm text-slate-500">Generating QR code…</p>}{error&&<p role="alert" className="text-sm text-red-700">The QR code could not be generated. Refresh the page and try again.</p>}{dataUrl&&<div className="flex flex-wrap items-center gap-5"><Image src={dataUrl} alt={`QR code for ${productName}`} width={160} height={160} unoptimized className="h-40 w-40 rounded-lg border border-slate-100 bg-white p-2"/><div className="flex flex-wrap gap-2"><a href={dataUrl} download={filename} className="inline-flex items-center gap-2 rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold text-slate-700 no-underline hover:border-[#168767]"><Download size={14}/>Download PNG</a><button type="button" onClick={printCode} className="inline-flex items-center gap-2 rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold text-slate-700 hover:border-[#168767]"><Printer size={14}/>Print QR</button></div>{printError&&<p role="alert" className="mb-0 text-xs text-amber-800">Allow pop-ups to print this QR code.</p>}</div>}</section>;
}
