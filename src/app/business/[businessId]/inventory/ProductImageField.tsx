'use client';

import Image from 'next/image';
import { ImagePlus, RotateCcw, Trash2 } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';

export default function ProductImageField({ initialUrl, hasCurrentImage }: { initialUrl?: string | null; hasCurrentImage?: boolean }) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [previewUrl, setPreviewUrl] = useState<string | null>(null);
  const [selectedName, setSelectedName] = useState('');
  const [removeCurrent, setRemoveCurrent] = useState(false);

  useEffect(() => () => {
    if (previewUrl) URL.revokeObjectURL(previewUrl);
  }, [previewUrl]);

  function onFileChange(event: React.ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    setPreviewUrl(file ? URL.createObjectURL(file) : null);
    setSelectedName(file?.name ?? '');
    if (file) setRemoveCurrent(false);
  }

  function clearSelection() {
    if (inputRef.current) inputRef.current.value = '';
    setPreviewUrl(null);
    setSelectedName('');
  }

  const shownImage = previewUrl ?? (removeCurrent ? null : initialUrl ?? null);
  return <section>
    <h2 className="mb-1 text-sm font-bold">Product image</h2>
    <p className="mb-4 text-xs text-slate-500">JPG, PNG, or WEBP. Maximum file size: 5 MB.</p>
    <div className="flex flex-wrap items-center gap-4">
      <div className="relative grid h-28 w-28 shrink-0 place-items-center overflow-hidden rounded-xl border border-slate-200 bg-slate-50 text-slate-400">
        {shownImage ? <Image src={shownImage} alt="Product preview" width={224} height={224} unoptimized className="h-full w-full object-cover"/> : <ImagePlus aria-hidden="true" size={28}/>}
      </div>
      <div className="min-w-[220px] flex-1">
        <input ref={inputRef} type="file" name="productImage" accept="image/jpeg,image/png,image/webp,.jpg,.jpeg,.png,.webp" onChange={onFileChange} className="block w-full text-sm text-slate-600 file:mr-3 file:rounded-lg file:border-0 file:bg-[#eff7f2] file:px-3 file:py-2 file:text-xs file:font-semibold file:text-[#168767]"/>
        {selectedName && <p className="mb-0 mt-2 break-all text-xs text-slate-500">Selected: {selectedName}</p>}
        <input type="hidden" name="removeImage" value={removeCurrent ? 'true' : 'false'}/>
        <div className="mt-3 flex flex-wrap gap-2">
          {previewUrl && <button type="button" onClick={clearSelection} className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold text-slate-600"><RotateCcw size={13}/>Undo selection</button>}
          {!previewUrl && hasCurrentImage && <button type="button" onClick={() => setRemoveCurrent(value => !value)} className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold text-slate-600">{removeCurrent ? <><RotateCcw size={13}/>Keep current image</> : <><Trash2 size={13}/>Remove image</>}</button>}
        </div>
      </div>
    </div>
  </section>;
}
