'use client';

import Link from 'next/link';
import { Camera, CameraOff, Search } from 'lucide-react';
import { useEffect, useRef, useState, useTransition } from 'react';
import { findProductByCode } from './actions';

type FoundProduct={id:string;name:string;sku:string;barcode:string|null};
type LookupResult={product:FoundProduct}|{error:'not-found'|'invalid'|'access'|'unavailable'|'lookup'};

export default function BarcodeScanner({businessId,businessName}:{businessId:string;businessName:string}){
  const videoRef=useRef<HTMLVideoElement>(null);
  const controlsRef=useRef<{stop:()=>void}|null>(null);
  const recentScans=useRef(new Map<string,number>());
  const [cameraActive,setCameraActive]=useState(false);
  const [cameraError,setCameraError]=useState('');
  const [cameraLoading,setCameraLoading]=useState(false);
  const [code,setCode]=useState('');
  const [message,setMessage]=useState('');
  const [result,setResult]=useState<FoundProduct|null>(null);
  const [isPending,startTransition]=useTransition();

  function lookup(value:string){
    const normalized=value.trim();
    if(!normalized)return;
    const now=Date.now();
    const previous=recentScans.current.get(normalized)??0;
    if(now-previous<2500)return;
    recentScans.current.set(normalized,now);
    setMessage('');setResult(null);setCode(normalized);
    startTransition(async()=>{
      const response=await findProductByCode(businessId,normalized) as LookupResult;
      if('product' in response){setResult(response.product);setMessage('');}
      else if(response.error==='not-found')setMessage(`No matching product was found in ${businessName}.`);
      else if(response.error==='access'||response.error==='unavailable')setMessage('Barcode lookup is unavailable for this business or your access level.');
      else if(response.error==='invalid')setMessage('Enter a valid barcode or BizAssist product QR code.');
      else setMessage('The product could not be looked up. Please try again.');
    });
  }

  useEffect(()=>{
    if(!cameraActive)return;
    let alive=true;
    const videoElement=videoRef.current;
    setCameraLoading(true);setCameraError('');
    if(!videoElement){setCameraLoading(false);setCameraActive(false);return;}
    if(!navigator.mediaDevices?.getUserMedia){setCameraError('This browser does not provide camera access. Enter the barcode manually instead.');setCameraLoading(false);setCameraActive(false);return;}
    void (async()=>{
      try{
        const [{BrowserMultiFormatReader,BarcodeFormat},{DecodeHintType}]=await Promise.all([import('@zxing/browser'),import('@zxing/library')]);
        if(!alive)return;
        const hints=new Map();
        hints.set(DecodeHintType.POSSIBLE_FORMATS,[BarcodeFormat.EAN_13,BarcodeFormat.EAN_8,BarcodeFormat.UPC_A,BarcodeFormat.UPC_E,BarcodeFormat.CODE_128,BarcodeFormat.CODE_39,BarcodeFormat.QR_CODE]);
        hints.set(DecodeHintType.TRY_HARDER,true);
        const reader=new BrowserMultiFormatReader(hints);
        const controls=await reader.decodeFromVideoDevice(undefined,videoElement,(decoded)=>{
          if(decoded&&alive){setCameraActive(false);lookup(decoded.getText());}
        });
        controlsRef.current=controls;
        if(!alive)controls.stop();
        else setCameraLoading(false);
      }catch(error){
        if(!alive)return;
        const name=error instanceof DOMException?error.name:'';
        setCameraError(name==='NotAllowedError'||name==='PermissionDeniedError'
          ?'Camera permission was denied. Allow camera access in your browser settings or enter the barcode manually.'
          :name==='NotFoundError'||name==='DevicesNotFoundError'
            ?'No camera was found. Enter the barcode manually instead.'
            :'The camera could not start. Check browser permissions and try again, or enter the barcode manually.');
        setCameraLoading(false);setCameraActive(false);
      }
    })();
    return()=>{
      alive=false;controlsRef.current?.stop();controlsRef.current=null;
      const stream=videoElement.srcObject;
      if(stream instanceof MediaStream)stream.getTracks().forEach(track=>track.stop());
    };
  // `lookup` is intentionally invoked only after the scanner detects a code.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  },[cameraActive,businessId]);

  function submitManual(event:React.FormEvent<HTMLFormElement>){event.preventDefault();lookup(code);}
  return <div className="grid gap-5 xl:grid-cols-[1fr_.8fr]">
    <section className="rounded-2xl border border-slate-100 bg-white p-5 sm:p-6">
      <h2 className="mb-1 text-sm font-bold">Camera scanner</h2>
      <p className="mb-4 text-xs text-slate-500">Scan a product barcode or a BizAssist product QR code for {businessName}.</p>
      {cameraActive||cameraLoading?<div className="overflow-hidden rounded-xl bg-slate-950"><video ref={videoRef} autoPlay muted playsInline className="aspect-video w-full object-cover"/><div className="flex items-center justify-between gap-3 p-3 text-xs text-white"><span>{cameraLoading?'Requesting camera access…':'Point the camera at a barcode or QR code.'}</span><button type="button" onClick={()=>setCameraActive(false)} className="rounded-lg border border-white/30 px-3 py-2 font-semibold">Stop camera</button></div></div>:<div className="grid min-h-48 place-items-center rounded-xl border border-dashed border-slate-200 bg-slate-50 px-4 text-center"><div><CameraOff size={24} className="mx-auto mb-2 text-slate-400"/><p className="mb-3 text-sm text-slate-500">Camera is off until you start scanning.</p><button type="button" onClick={()=>{setCameraError('');setCameraActive(true);}} className="inline-flex items-center gap-2 rounded-xl bg-[#168767] px-4 py-2.5 text-sm font-semibold text-white"><Camera size={16}/>Start camera</button></div></div>}
      {cameraError&&<p role="alert" className="mb-0 mt-3 rounded-lg bg-amber-50 p-3 text-sm text-amber-900">{cameraError}</p>}
      <p className="mb-0 mt-4 text-xs text-slate-400">Camera access requires HTTPS, except on localhost. The camera is only requested after you choose Start camera.</p>
    </section>
    <section className="rounded-2xl border border-slate-100 bg-white p-5 sm:p-6">
      <h2 className="mb-1 text-sm font-bold">Enter a code manually</h2>
      <p className="mb-4 text-xs text-slate-500">Use this when the camera is unavailable or permission is denied.</p>
      <form onSubmit={submitManual} className="flex flex-col gap-3 sm:flex-row"><input value={code} onChange={event=>setCode(event.target.value)} maxLength={128} autoComplete="off" aria-label="Barcode or QR code" placeholder="Barcode or BizAssist QR code" className="min-w-0 flex-1 rounded-xl border border-slate-200 px-3.5 py-2.5 text-sm outline-none focus:border-[#168767]"/><button disabled={isPending||!code.trim()} className="inline-flex items-center justify-center gap-2 rounded-xl bg-[#168767] px-4 py-2.5 text-sm font-semibold text-white disabled:opacity-60"><Search size={15}/>{isPending?'Searching…':'Find product'}</button></form>
      {isPending&&<p role="status" className="mb-0 mt-4 text-sm text-slate-500">Looking up this code in the selected business…</p>}
      {message&&<p role="alert" className="mb-0 mt-4 rounded-lg bg-amber-50 p-3 text-sm text-amber-900">{message}</p>}
      {result&&<div role="status" className="mt-4 rounded-xl border border-emerald-100 bg-emerald-50 p-4"><p className="mb-1 text-xs font-semibold uppercase tracking-wide text-emerald-800">Product found</p><p className="mb-1 font-semibold text-ink">{result.name}</p><p className="mb-3 text-xs text-slate-600">SKU {result.sku}{result.barcode?` · Barcode ${result.barcode}`:''}</p><Link href={`/business/${businessId}/inventory/${result.id}`} className="text-sm font-semibold text-[#168767] no-underline">Open product details →</Link></div>}
    </section>
  </div>;
}
