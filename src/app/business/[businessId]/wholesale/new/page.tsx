import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import BusinessShell from '@/components/business/BusinessShell';
import { getBusinessContext } from '@/lib/business-context';
import TransferForm from '../TransferForm';

export default async function NewWholesaleTransferPage({params,searchParams}:{params:Promise<{businessId:string}>;searchParams:Promise<{error?:string}>}){
  const {businessId}=await params;const filters=await searchParams;const {business,user,businesses,role,enabledModules,supabase}=await getBusinessContext(businessId);
  if(!enabledModules.has('wholesale_transfers')||!enabledModules.has('products')||!enabledModules.has('inventory')||!business.inventory_enabled)notFound();
  if(!['owner','manager','sales','inventory'].includes(role))notFound();
  const candidateIds=businesses.filter(item=>item.id!==businessId).map(item=>item.id);
  const [{data:moduleRows},{data:products,error:productError},{data:partnerLinks}]=await Promise.all([
    candidateIds.length?supabase.from('business_modules').select('business_id,module_id,enabled').in('business_id',candidateIds).in('module_id',['wholesale_transfers','inventory','products']):Promise.resolve({data:[],error:null}),
    supabase.rpc('get_wholesale_sellable_inventory',{p_business_id:businessId}),
    supabase.from('wholesale_business_links').select('buyer_business_id,buyer_name').eq('seller_business_id',businessId).eq('status','accepted'),
  ]);
  const buyerReady=new Set<string>();for(const candidate of candidateIds){const modules=(moduleRows??[]).filter(row=>row.business_id===candidate);if(['wholesale_transfers','inventory','products'].every(id=>modules.some(row=>row.module_id===id&&row.enabled)))buyerReady.add(candidate);}
  const buyersById=new Map(businesses.filter(item=>buyerReady.has(item.id)).map(item=>[item.id,{id:item.id,name:item.name}]));
  for(const link of partnerLinks??[])buyersById.set(link.buyer_business_id,{id:link.buyer_business_id,name:link.buyer_name});
  const buyers=[...buyersById.values()];
  return <BusinessShell business={business} userEmail={user.email??''} businesses={businesses} enabledModules={enabledModules} role={role} active="wholesale">
    <div className="mb-6"><Link href={`/business/${businessId}/wholesale`} className="text-xs font-semibold text-[#168767] no-underline">← Wholesale invoices</Link><h1 className="font-display mb-1 mt-3 text-2xl font-extrabold">Create a product transfer</h1><p className="m-0 text-sm text-slate-500">Invoice number is assigned automatically when submitted. Seller stock is reserved in the same database transaction.</p></div>
    {productError?<p role="alert" className="rounded-xl bg-amber-50 p-4 text-sm text-amber-900">Seller inventory could not be loaded. Confirm the inventory migration is applied.</p>:!buyers.length?<section className="rounded-2xl border border-dashed border-slate-200 bg-white p-8 text-center"><h2 className="mb-1 text-base font-bold">No eligible buyer business</h2><p className="mx-auto mb-0 max-w-lg text-sm text-slate-500">The buyer must be a business you can access or an approved wholesale connection. You can request a connection from the Wholesale invoices page.</p><Link href={`/business/${businessId}/wholesale`} className="mt-4 inline-block text-sm font-semibold text-[#168767] no-underline">Manage business connections</Link></section>:!products?.length?<p className="rounded-xl border border-slate-100 bg-white p-5 text-sm text-slate-500">Add product stock before creating an invoice. No products with available stock were found.</p>:<TransferForm businessId={businessId} buyers={buyers} products={products} requestKey={randomUUID()} error={filters.error}/>}
  </BusinessShell>;
}
