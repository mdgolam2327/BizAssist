import Image from 'next/image';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { AlertTriangle } from 'lucide-react';
import BusinessShell from '@/components/business/BusinessShell';
import { getBusinessContext } from '@/lib/business-context';
import { addProductImageUrls } from '@/lib/product-images';

export default async function LowStockPage({params}:{params:Promise<{businessId:string}>}){
  const {businessId}=await params;
  const {business,user,businesses,role,enabledModules,supabase}=await getBusinessContext(businessId);
  if(!business.inventory_enabled||!enabledModules.has('inventory')||!enabledModules.has('low_stock'))notFound();

  const {data:alerts,error}=await supabase.from('product_low_stock_alerts')
    .select('id,product_id,current_quantity,minimum_quantity,suggested_quantity,created_at')
    .eq('business_id',businessId).is('resolved_at',null).order('created_at',{ascending:false});
  const productIds=[...new Set((alerts??[]).map(alert=>alert.product_id))];
  const productsResult=productIds.length
    ?await supabase.from('product_inventory').select('id,name,sku,image_path,unit,on_hand,min_stock').eq('business_id',businessId).in('id',productIds)
    :{data:[],error:null};
  const products=await addProductImageUrls(supabase,productsResult.data??[]);
  const productsById=new Map(products.map(product=>[product.id,product]));
  const failed=Boolean(error||productsResult.error);

  return <BusinessShell business={business} userEmail={user.email??''} businesses={businesses} enabledModules={enabledModules} role={role} active="low_stock">
    <div className="mb-6"><p className="mb-2 text-xs font-bold uppercase tracking-[.16em] text-[#168767]">Inventory alerts</p><h1 className="font-display m-0 text-3xl font-extrabold">Low stock</h1><p className="mb-0 mt-2 text-sm text-slate-500">Products at or below their minimum stock level. Purchase suggestions are advisory only.</p></div>
    {failed?<div role="alert" className="rounded-xl bg-amber-50 p-4 text-sm text-amber-900">Low-stock alerts could not be loaded. Confirm the latest BizAssist inventory-alert migration has been applied.</div>:!alerts?.length?<div className="rounded-2xl border border-dashed border-slate-200 bg-white px-6 py-12 text-center"><AlertTriangle className="mx-auto text-slate-300" size={28}/><h2 className="mb-1 mt-4 text-base font-bold">No active low-stock alerts</h2><p className="mx-auto mb-0 max-w-md text-sm text-slate-500">Products appear here when available stock reaches or falls below their configured minimum.</p><Link href={`/business/${businessId}/inventory`} className="mt-4 inline-block text-sm font-semibold text-[#168767] no-underline">View products</Link></div>:<div className="overflow-x-auto rounded-2xl border border-slate-100 bg-white"><table className="w-full min-w-[760px] border-collapse text-left text-sm"><thead className="bg-slate-50 text-xs text-slate-500"><tr><th className="px-4 py-3 font-semibold">Product</th><th className="px-4 py-3 font-semibold">Available</th><th className="px-4 py-3 font-semibold">Minimum</th><th className="px-4 py-3 font-semibold">Suggested purchase</th><th className="px-4 py-3 font-semibold">Alert since</th></tr></thead><tbody>{alerts.map(alert=>{const product=productsById.get(alert.product_id);if(!product)return null;const available=Number(product.on_hand);const minimum=Number(product.min_stock);const suggestion=Math.max(minimum-available,0);return <tr key={alert.id} className="border-t border-slate-100"><td className="px-4 py-3"><Link href={`/business/${businessId}/inventory/${product.id}`} className="flex items-center gap-3 font-semibold text-ink no-underline hover:text-[#168767]"><span className="grid h-11 w-11 shrink-0 place-items-center overflow-hidden rounded-lg border border-slate-100 bg-slate-50">{product.imageUrl?<Image src={product.imageUrl} alt={product.name} width={88} height={88} unoptimized className="h-full w-full object-cover"/>:<span className="text-[10px] font-medium text-slate-400">No image</span>}</span><span>{product.name}<span className="mt-0.5 block text-xs font-normal text-slate-400">SKU {product.sku}</span></span></Link></td><td className="px-4 py-3 font-semibold text-amber-800">{available.toLocaleString()} {product.unit}</td><td className="px-4 py-3">{minimum.toLocaleString()} {product.unit}</td><td className="px-4 py-3">{suggestion.toLocaleString()} {product.unit}<span className="block text-xs text-slate-400">To reach minimum</span></td><td className="px-4 py-3 text-slate-500">{new Date(alert.created_at).toLocaleDateString()}</td></tr>})}</tbody></table></div>}
  </BusinessShell>;
}
