import Link from 'next/link';
import { notFound } from 'next/navigation';
import BusinessShell from '@/components/business/BusinessShell';
import { getBusinessContext } from '@/lib/business-context';
import BarcodeScanner from './BarcodeScanner';

export default async function BarcodePage({params}:{params:Promise<{businessId:string}>}){
  const {businessId}=await params;
  const {business,user,businesses,role,enabledModules}=await getBusinessContext(businessId);
  if(!enabledModules.has('products')||!enabledModules.has('barcode'))notFound();
  return <BusinessShell business={business} userEmail={user.email??''} businesses={businesses} enabledModules={enabledModules} role={role} active="barcode">
    <div className="mb-6"><Link href={`/business/${businessId}/inventory`} className="text-xs font-semibold text-[#168767] no-underline">← {business.name} products</Link><h1 className="font-display mb-1 mt-3 text-2xl font-extrabold">Barcode scanner</h1><p className="m-0 text-sm text-slate-500">Find a product by scanning its barcode or BizAssist QR code.</p></div>
    <BarcodeScanner businessId={businessId} businessName={business.name}/>
  </BusinessShell>;
}
