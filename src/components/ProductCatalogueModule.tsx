import { useCallback, useEffect, useMemo, useState } from 'react';
import type { FormEvent } from 'react';
import { AlertCircle, Archive, CheckCircle2, CirclePlus, Edit3, Leaf, Package, RefreshCw, Search, Tag, X } from 'lucide-react';

type Unit = { unit_id: string; unit_code: string; unit_name: string; unit_symbol: string | null; dimension_code: string };
type Category = { product_category_id: string; parent_category_id: string | null; category_code: string; category_name: string; category_description: string | null; display_order: number; is_active: boolean };
type Variant = { product_variant_id: string; variant_code: string; variant_name: string; packaging_quantity: number | null; packaging_unit_name: string | null; barcode: string | null; is_default: boolean };
type Product = {
  product_id: string; product_category_id: string; category_name: string; product_code: string; product_name: string;
  product_description: string | null; default_unit_id: string; unit_name: string; unit_symbol: string | null;
  is_perishable: boolean; requires_expiry: boolean; requires_lot_tracking: boolean; requires_quality_inspection: boolean;
  product_status: string; created_at: string; created_by: string; variants: Variant[];
};
type Props = { supabase: any; permissions: string[]; userId: string };
const blankProduct = { categoryId: '', code: '', name: '', description: '', unitId: '', perishable: false, expiry: false, lot: true, quality: true, variantName: '', packQty: '', packUnitId: '', barcode: '' };
const blankCategory = { code: '', name: '', parentId: '', description: '' };
const badge: Record<string,string> = { ACTIVE:'bg-emerald-50 text-emerald-700', DRAFT:'bg-amber-50 text-amber-700', INACTIVE:'bg-stone-100 text-stone-600', DISCONTINUED:'bg-orange-50 text-orange-700', ARCHIVED:'bg-red-50 text-red-700' };

export default function ProductCatalogueModule({ supabase, permissions, userId }: Props) {
  const [products,setProducts] = useState<Product[]>([]);
  const [categories,setCategories] = useState<Category[]>([]);
  const [units,setUnits] = useState<Unit[]>([]);
  const [loading,setLoading] = useState(true);
  const [refreshing,setRefreshing] = useState(false);
  const [error,setError] = useState('');
  const [notice,setNotice] = useState('');
  const [search,setSearch] = useState('');
  const [filter,setFilter] = useState('ALL');
  const [productForm,setProductForm] = useState(blankProduct);
  const [categoryForm,setCategoryForm] = useState(blankCategory);
  const [showProduct,setShowProduct] = useState(false);
  const [showCategory,setShowCategory] = useState(false);
  const [saving,setSaving] = useState(false);
  const [formError,setFormError] = useState('');
  const [editing,setEditing] = useState<Product|null>(null);
  const [editReason,setEditReason] = useState('');
  const [statusProduct,setStatusProduct] = useState<Product|null>(null);
  const [newStatus,setNewStatus] = useState('INACTIVE');
  const [statusReason,setStatusReason] = useState('');

  const canRead = permissions.includes('catalog.products.read');
  const canCreate = permissions.includes('catalog.products.create');
  const canUpdate = permissions.includes('catalog.products.update');
  const canApprove = permissions.includes('catalog.products.approve');
  const canManageCategories = permissions.includes('catalog.categories.manage');

  const load = useCallback(async (quiet = false) => {
    if (quiet) setRefreshing(true); else setLoading(true);
    setError('');
    try {
      const results = await Promise.all([supabase.rpc('list_catalog_reference_data'),supabase.rpc('list_catalog_products')]);
      if (results[0].error) throw results[0].error;
      if (results[1].error) throw results[1].error;
      setCategories(results[0].data?.categories || []);
      setUnits(results[0].data?.units || []);
      setProducts(Array.isArray(results[1].data) ? results[1].data : []);
    } catch (e) { setError(e instanceof Error ? e.message : 'Could not load catalogue.'); }
    finally { setLoading(false); setRefreshing(false); }
  },[supabase]);

  useEffect(() => { void load(); },[load]);

  const visible = useMemo(() => products.filter(p => {
    const matchesStatus = filter === 'ALL' || p.product_status === filter;
    const terms = [p.product_code,p.product_name,p.category_name].concat((p.variants||[]).map(v => v.variant_code+' '+v.variant_name+' '+(v.barcode||''))).join(' ').toLowerCase();
    return matchesStatus && (!search.trim() || terms.includes(search.trim().toLowerCase()));
  }),[products,filter,search]);

  const stats = {
    total: products.length,
    active: products.filter(p => p.product_status === 'ACTIVE').length,
    draft: products.filter(p => p.product_status === 'DRAFT').length,
    perishable: products.filter(p => p.is_perishable).length,
  };

  async function submitCategory(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); setSaving(true); setFormError(''); setNotice('');
    try {
      const {error: rpcError} = await supabase.rpc('create_product_category',{
        p_category_code:categoryForm.code.trim().toUpperCase(),p_category_name:categoryForm.name.trim(),
        p_parent_category_id:categoryForm.parentId || null,p_category_description:categoryForm.description.trim() || null,p_display_order:0
      });
      if (rpcError) throw rpcError;
      setShowCategory(false); setCategoryForm(blankCategory); setNotice('Category created.'); await load(true);
    } catch(e) { setFormError(e instanceof Error ? e.message : 'Category could not be created.'); }
    finally { setSaving(false); }
  }

  async function submitProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); setSaving(true); setFormError(''); setNotice('');
    try {
      const {error: rpcError} = await supabase.rpc('create_catalog_product',{
        p_product_category_id:productForm.categoryId,p_product_code:productForm.code.trim().toUpperCase(),
        p_product_name:productForm.name.trim(),p_product_description:productForm.description.trim() || null,
        p_default_unit_id:productForm.unitId,p_is_perishable:productForm.perishable,
        p_requires_expiry:productForm.perishable && productForm.expiry,p_requires_lot_tracking:productForm.lot,
        p_requires_quality_inspection:productForm.quality,p_default_variant_name:productForm.variantName.trim() || null,
        p_packaging_quantity:productForm.packQty ? Number(productForm.packQty) : null,
        p_packaging_unit_id:productForm.packQty ? productForm.packUnitId || null : null,p_barcode:productForm.barcode.trim() || null
      });
      if (rpcError) throw rpcError;
      setShowProduct(false); setProductForm(blankProduct);
      setNotice('Product saved as DRAFT. Independent approval is required before activation.'); await load(true);
    } catch(e) { setFormError(e instanceof Error ? e.message : 'Product could not be registered.'); }
    finally { setSaving(false); }
  }

  async function submitEdit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); if (!editing) return;
    const data = new FormData(event.currentTarget); setSaving(true); setFormError('');
    try {
      const {error: rpcError} = await supabase.rpc('update_catalog_product',{
        p_product_id:editing.product_id,p_product_category_id:String(data.get('categoryId')),
        p_product_name:String(data.get('name')).trim(),p_product_description:String(data.get('description')||'').trim() || null,
        p_default_unit_id:String(data.get('unitId')),p_is_perishable:data.get('perishable')==='on',
        p_requires_expiry:data.get('expiry')==='on',p_requires_lot_tracking:data.get('lot')==='on',
        p_requires_quality_inspection:data.get('quality')==='on',p_reason:editReason.trim()
      });
      if (rpcError) throw rpcError;
      setEditing(null); setEditReason(''); setNotice('Product details updated and audit event recorded.'); await load(true);
    } catch(e) { setFormError(e instanceof Error ? e.message : 'Product update failed.'); }
    finally { setSaving(false); }
  }

  async function approve(product: Product) {
    const reason = window.prompt('Approval reason for '+product.product_code+':');
    if (!reason?.trim()) return;
    const {error: rpcError} = await supabase.rpc('activate_catalog_product',{p_product_id:product.product_id,p_reason:reason.trim()});
    if (rpcError) { setError(rpcError.message); return; }
    setNotice(product.product_code+' activated.'); await load(true);
  }

  async function submitStatus(event: FormEvent<HTMLFormElement>) {
    event.preventDefault(); if (!statusProduct) return;
    setSaving(true); setFormError('');
    try {
      const {error: rpcError} = await supabase.rpc('update_catalog_product_status',{
        p_product_id:statusProduct.product_id,p_new_status:newStatus,p_reason:statusReason.trim()
      });
      if (rpcError) throw rpcError;
      setNotice(statusProduct.product_code+' status changed to '+newStatus+'.');
      setStatusProduct(null); setStatusReason(''); await load(true);
    } catch(e) { setFormError(e instanceof Error ? e.message : 'Status update failed.'); }
    finally { setSaving(false); }
  }

  if (!canRead) return <div className="rounded-2xl border border-amber-200 bg-amber-50 p-6 text-sm text-amber-800">Your account is not authorised to view the product catalogue.</div>;

  return <div className="space-y-6">
    <div className="flex flex-col justify-between gap-4 lg:flex-row lg:items-end">
      <div><p className="text-xs font-bold tracking-[.18em] text-orange-600">COMMERCIAL / MASTER DATA</p><h2 className="mt-2 text-3xl font-semibold tracking-tight">Product catalogue</h2><p className="mt-2 max-w-2xl text-sm leading-6 text-stone-500">Controlled master records for the goods MAEL FOODS sources, handles and sells. Products remain drafts until independently approved.</p></div>
      <div className="flex flex-wrap gap-2">
        {canManageCategories && <button onClick={()=>{setFormError('');setShowCategory(true);}} className="rounded-xl border border-stone-200 bg-white px-4 py-2.5 text-sm font-semibold text-stone-700 hover:border-orange-300"><Tag size={15} className="mr-2 inline"/>New category</button>}
        {canCreate && <button onClick={()=>{setFormError('');setShowProduct(true);}} className="rounded-xl bg-orange-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-orange-700"><CirclePlus size={16} className="mr-2 inline"/>Register product</button>}
      </div>
    </div>
    {notice && <div role="status" className="rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-800"><CheckCircle2 size={16} className="mr-2 inline"/>{notice}</div>}
    {error && <div role="alert" className="rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700"><AlertCircle size={16} className="mr-2 inline"/>{error}</div>}
    <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
      {[['All products',stats.total,Package],['Active products',stats.active,CheckCircle2],['Awaiting approval',stats.draft,AlertCircle],['Perishable products',stats.perishable,Leaf]].map(([label,value,Icon]:any)=><div key={label} className="rounded-2xl border border-stone-200 bg-white p-4"><div className="flex items-center justify-between"><p className="text-xs font-medium text-stone-500">{label}</p><Icon size={17} className="text-orange-600"/></div><p className="mt-3 text-2xl font-semibold tabular-nums">{value}</p></div>)}
    </div>
    <section className="overflow-hidden rounded-2xl border border-stone-200 bg-white">
      <div className="flex flex-col gap-3 border-b border-stone-100 p-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="relative min-w-0 flex-1 sm:max-w-md"><Search size={16} className="absolute left-3 top-1/2 -translate-y-1/2 text-stone-400"/><input value={search} onChange={e=>setSearch(e.target.value)} placeholder="Search product, code, category, barcode…" className="w-full rounded-xl border border-stone-200 py-2.5 pl-9 pr-3 text-sm outline-none focus:border-orange-400"/></div>
        <div className="flex gap-2"><select value={filter} onChange={e=>setFilter(e.target.value)} className="rounded-xl border border-stone-200 bg-white px-3 py-2.5 text-sm"><option value="ALL">All statuses</option><option value="DRAFT">Draft</option><option value="ACTIVE">Active</option><option value="INACTIVE">Inactive</option><option value="DISCONTINUED">Discontinued</option><option value="ARCHIVED">Archived</option></select><button onClick={()=>void load(true)} disabled={refreshing} aria-label="Refresh catalogue" className="rounded-xl border border-stone-200 p-2.5 text-stone-500"><RefreshCw size={16} className={refreshing?'animate-spin':''}/></button></div>
      </div>
      {loading ? <div className="p-12 text-center text-sm text-stone-500">Loading product catalogue…</div> : visible.length===0 ? <div className="p-12 text-center"><Package size={28} className="mx-auto text-stone-300"/><p className="mt-3 text-sm font-semibold text-stone-700">No matching products</p><p className="mt-1 text-xs text-stone-400">Register a product or adjust the filters.</p></div> :
      <div className="overflow-x-auto"><table className="w-full min-w-[900px] text-left"><thead className="bg-stone-50 text-[11px] uppercase tracking-wide text-stone-500"><tr><th className="px-5 py-3">Product</th><th className="px-4 py-3">Category</th><th className="px-4 py-3">Base unit</th><th className="px-4 py-3">Handling controls</th><th className="px-4 py-3">Variants</th><th className="px-4 py-3">Status</th><th className="px-5 py-3 text-right">Actions</th></tr></thead><tbody className="divide-y divide-stone-100">
        {visible.map(p=><tr key={p.product_id} className="align-top hover:bg-stone-50/70">
          <td className="px-5 py-4"><p className="font-mono text-[11px] text-stone-400">{p.product_code}</p><p className="mt-1 text-sm font-semibold text-stone-800">{p.product_name}</p>{p.product_description && <p className="mt-1 max-w-xs text-xs text-stone-500">{p.product_description}</p>}</td>
          <td className="px-4 py-4 text-sm text-stone-600">{p.category_name}</td><td className="px-4 py-4 text-sm text-stone-600">{p.unit_name}{p.unit_symbol?' ('+p.unit_symbol+')':''}</td>
          <td className="px-4 py-4"><div className="flex flex-wrap gap-1">{p.is_perishable&&<span className="rounded-full bg-orange-50 px-2 py-1 text-[10px] text-orange-700">Perishable</span>}{p.requires_expiry&&<span className="rounded-full bg-amber-50 px-2 py-1 text-[10px] text-amber-700">Expiry</span>}{p.requires_quality_inspection&&<span className="rounded-full bg-blue-50 px-2 py-1 text-[10px] text-blue-700">QC</span>}{p.requires_lot_tracking&&<span className="rounded-full bg-stone-100 px-2 py-1 text-[10px] text-stone-600">Lot tracked</span>}</div></td>
          <td className="px-4 py-4 text-xs text-stone-600">{p.variants?.length?p.variants.map(v=><p key={v.product_variant_id} className="mb-1">{v.variant_name}{v.packaging_quantity&&v.packaging_unit_name?' · '+v.packaging_quantity+' '+v.packaging_unit_name:''}</p>):'—'}</td>
          <td className="px-4 py-4"><span className={'rounded-full px-2.5 py-1 text-[10px] font-semibold '+(badge[p.product_status]||badge.DRAFT)}>{p.product_status}</span></td>
          <td className="px-5 py-4"><div className="flex justify-end gap-1.5">
            {canUpdate&&['DRAFT','INACTIVE'].includes(p.product_status)&&<button onClick={()=>{setEditing(p);setFormError('');}} title="Edit product" className="rounded-lg border border-stone-200 p-2 text-stone-500 hover:border-orange-300"><Edit3 size={14}/></button>}
            {p.product_status==='DRAFT'&&canApprove&&(p.created_by===userId?<span title="A different authorised user must approve this product" className="px-2 py-2 text-[10px] text-amber-700">Maker-checker</span>:<button onClick={()=>void approve(p)} className="rounded-lg bg-emerald-600 px-3 py-2 text-xs font-semibold text-white">Activate</button>)}
            {canUpdate&&p.product_status==='ACTIVE'&&<button onClick={()=>{setStatusProduct(p);setNewStatus('INACTIVE');setStatusReason('');setFormError('');}} title="Change status" className="rounded-lg border border-stone-200 p-2 text-stone-500"><Archive size={14}/></button>}
          </div></td>
        </tr>)}
      </tbody></table></div>}
      <div className="flex flex-col gap-1 border-t border-stone-100 bg-stone-50/60 px-5 py-3 text-[11px] text-stone-400 sm:flex-row sm:justify-between"><span>{visible.length} of {products.length} product records</span><span>Draft products cannot be used in operational transactions.</span></div>
    </section>

    {showCategory&&<div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-stone-950/40 p-4"><section role="dialog" aria-modal="true" className="w-full max-w-lg rounded-2xl bg-white shadow-2xl"><div className="flex items-center justify-between border-b border-stone-100 p-5"><div><p className="text-xs font-bold tracking-widest text-orange-600">MASTER DATA</p><h3 className="mt-1 text-xl font-semibold">Create category</h3></div><button onClick={()=>setShowCategory(false)} className="rounded-lg p-2 text-stone-400"><X size={18}/></button></div><form onSubmit={submitCategory} className="space-y-4 p-5">
      <label className="block text-sm font-medium">Category code<input required maxLength={40} value={categoryForm.code} onChange={e=>setCategoryForm(v=>({...v,code:e.target.value.toUpperCase().replace(/[^A-Z0-9_-]/g,'')}))} placeholder="FRESH_PRODUCE" className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      <label className="block text-sm font-medium">Category name<input required value={categoryForm.name} onChange={e=>setCategoryForm(v=>({...v,name:e.target.value}))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      <label className="block text-sm font-medium">Parent category<select value={categoryForm.parentId} onChange={e=>setCategoryForm(v=>({...v,parentId:e.target.value}))} className="mt-1.5 w-full rounded-xl border border-stone-200 bg-white px-3 py-2.5 font-normal"><option value="">Top-level</option>{categories.filter(c=>c.is_active).map(c=><option key={c.product_category_id} value={c.product_category_id}>{c.category_name}</option>)}</select></label>
      <label className="block text-sm font-medium">Description<textarea rows={2} value={categoryForm.description} onChange={e=>setCategoryForm(v=>({...v,description:e.target.value}))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      {formError&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700">{formError}</p>}
      <div className="flex justify-end gap-2 border-t border-stone-100 pt-4"><button type="button" onClick={()=>setShowCategory(false)} className="rounded-xl border border-stone-200 px-4 py-2.5 text-sm">Cancel</button><button disabled={saving} className="rounded-xl bg-orange-600 px-4 py-2.5 text-sm font-semibold text-white">{saving?'Saving…':'Create category'}</button></div>
    </form></section></div>}

    {showProduct&&<div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-stone-950/40 p-4 sm:p-6"><section role="dialog" aria-modal="true" className="my-auto w-full max-w-3xl rounded-2xl bg-white shadow-2xl"><div className="flex items-center justify-between border-b border-stone-100 p-5"><div><p className="text-xs font-bold tracking-widest text-orange-600">PRODUCT MASTER RECORD</p><h3 className="mt-1 text-xl font-semibold">Register product</h3></div><button onClick={()=>setShowProduct(false)} className="rounded-lg p-2 text-stone-400"><X size={18}/></button></div><form onSubmit={submitProduct} className="space-y-5 p-5">
      <div className="grid gap-4 sm:grid-cols-2"><label className="text-sm font-medium">Product code *<input required maxLength={50} value={productForm.code} onChange={e=>setProductForm(v=>({...v,code:e.target.value.toUpperCase().replace(/[^A-Z0-9_-]/g,'')}))} placeholder="RICE_PADDY" className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label><label className="text-sm font-medium">Product name *<input required value={productForm.name} onChange={e=>setProductForm(v=>({...v,name:e.target.value}))} placeholder="Rice" className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      <label className="text-sm font-medium">Category *<select required value={productForm.categoryId} onChange={e=>setProductForm(v=>({...v,categoryId:e.target.value}))} className="mt-1.5 w-full rounded-xl border border-stone-200 bg-white px-3 py-2.5 font-normal"><option value="">Select category</option>{categories.filter(c=>c.is_active).map(c=><option key={c.product_category_id} value={c.product_category_id}>{c.category_name}</option>)}</select></label>
      <label className="text-sm font-medium">Base unit *<select required value={productForm.unitId} onChange={e=>setProductForm(v=>({...v,unitId:e.target.value}))} className="mt-1.5 w-full rounded-xl border border-stone-200 bg-white px-3 py-2.5 font-normal"><option value="">Select unit</option>{units.map(u=><option key={u.unit_id} value={u.unit_id}>{u.unit_name} ({u.unit_code})</option>)}</select></label></div>
      <label className="block text-sm font-medium">Description<textarea rows={2} value={productForm.description} onChange={e=>setProductForm(v=>({...v,description:e.target.value}))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      <div className="rounded-xl border border-stone-200 p-4"><h4 className="text-sm font-semibold">Default packaging variant <span className="font-normal text-stone-400">(optional)</span></h4><div className="mt-3 grid gap-3 sm:grid-cols-2"><label className="text-sm font-medium">Variant name<input value={productForm.variantName} onChange={e=>setProductForm(v=>({...v,variantName:e.target.value}))} placeholder="25 kg bag" className="mt-1.5 w-full rounded-lg border border-stone-200 px-3 py-2.5 font-normal"/></label><label className="text-sm font-medium">Barcode<input value={productForm.barcode} onChange={e=>setProductForm(v=>({...v,barcode:e.target.value}))} className="mt-1.5 w-full rounded-lg border border-stone-200 px-3 py-2.5 font-normal"/></label><label className="text-sm font-medium">Pack quantity<input type="number" min="0.000001" step="any" value={productForm.packQty} onChange={e=>setProductForm(v=>({...v,packQty:e.target.value}))} placeholder="25" className="mt-1.5 w-full rounded-lg border border-stone-200 px-3 py-2.5 font-normal"/></label><label className="text-sm font-medium">Packaging unit<select value={productForm.packUnitId} onChange={e=>setProductForm(v=>({...v,packUnitId:e.target.value}))} className="mt-1.5 w-full rounded-lg border border-stone-200 bg-white px-3 py-2.5 font-normal"><option value="">Select unit</option>{units.map(u=><option key={u.unit_id} value={u.unit_id}>{u.unit_name} ({u.unit_code})</option>)}</select></label></div><p className="mt-2 text-[11px] text-stone-400">Packaging quantity and unit must be supplied together. Variant code is generated automatically.</p></div>
      <div className="rounded-xl border border-stone-200 p-4"><h4 className="text-sm font-semibold">Handling and traceability</h4><div className="mt-3 grid gap-3 sm:grid-cols-2">
        <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={productForm.perishable} onChange={e=>setProductForm(v=>({...v,perishable:e.target.checked,expiry:e.target.checked?v.expiry:false}))} className="mt-0.5 accent-orange-600"/><span><b>Perishable product</b><small className="block text-xs text-stone-400">Shelf-life aware handling.</small></span></label>
        <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={productForm.expiry} disabled={!productForm.perishable} onChange={e=>setProductForm(v=>({...v,expiry:e.target.checked}))} className="mt-0.5 accent-orange-600"/><span><b>Expiry date required</b><small className="block text-xs text-stone-400">Expiry recorded for tracked lots.</small></span></label>
        <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={productForm.lot} onChange={e=>setProductForm(v=>({...v,lot:e.target.checked}))} className="mt-0.5 accent-orange-600"/><span><b>Lot / batch tracking</b><small className="block text-xs text-stone-400">Recommended for traceability.</small></span></label>
        <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={productForm.quality} onChange={e=>setProductForm(v=>({...v,quality:e.target.checked}))} className="mt-0.5 accent-orange-600"/><span><b>Quality inspection required</b><small className="block text-xs text-stone-400">Quality disposition before sale.</small></span></label>
      </div></div>
      {formError&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700">{formError}</p>}
      <div className="flex flex-col-reverse justify-end gap-2 border-t border-stone-100 pt-4 sm:flex-row"><button type="button" onClick={()=>setShowProduct(false)} className="rounded-xl border border-stone-200 px-4 py-2.5 text-sm">Cancel</button><button disabled={saving||!categories.some(c=>c.is_active)||!units.length} className="rounded-xl bg-orange-600 px-4 py-2.5 text-sm font-semibold text-white">{saving?'Registering…':'Save as draft'}</button></div>
    </form></section></div>}

    {editing&&<div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-stone-950/40 p-4"><section role="dialog" aria-modal="true" className="my-auto w-full max-w-2xl rounded-2xl bg-white shadow-2xl"><div className="flex items-center justify-between border-b border-stone-100 p-5"><div><p className="text-xs font-bold tracking-widest text-orange-600">EDIT DRAFT / INACTIVE PRODUCT</p><h3 className="mt-1 text-xl font-semibold">{editing.product_code}</h3></div><button onClick={()=>setEditing(null)} className="rounded-lg p-2 text-stone-400"><X size={18}/></button></div><form onSubmit={submitEdit} className="space-y-4 p-5">
      <label className="block text-sm font-medium">Product name<input name="name" required defaultValue={editing.product_name} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      <label className="block text-sm font-medium">Category<select name="categoryId" required defaultValue={editing.product_category_id} className="mt-1.5 w-full rounded-xl border border-stone-200 bg-white px-3 py-2.5 font-normal">{categories.filter(c=>c.is_active).map(c=><option key={c.product_category_id} value={c.product_category_id}>{c.category_name}</option>)}</select></label>
      <label className="block text-sm font-medium">Base unit<select name="unitId" required defaultValue={editing.default_unit_id} className="mt-1.5 w-full rounded-xl border border-stone-200 bg-white px-3 py-2.5 font-normal">{units.map(u=><option key={u.unit_id} value={u.unit_id}>{u.unit_name} ({u.unit_code})</option>)}</select></label>
      <label className="block text-sm font-medium">Description<textarea name="description" rows={2} defaultValue={editing.product_description||''} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      <div className="grid gap-3 sm:grid-cols-2">{[['perishable','Perishable',editing.is_perishable],['expiry','Expiry required',editing.requires_expiry],['lot','Lot / batch tracking',editing.requires_lot_tracking],['quality','Quality inspection required',editing.requires_quality_inspection]].map((item:any)=><label key={item[0]} className="flex items-center gap-2 text-sm"><input name={item[0]} type="checkbox" defaultChecked={item[2]} className="accent-orange-600"/>{item[1]}</label>)}</div>
      <label className="block text-sm font-medium">Reason for change *<textarea required rows={2} value={editReason} onChange={e=>setEditReason(e.target.value)} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>
      {formError&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700">{formError}</p>}
      <div className="flex justify-end gap-2 border-t border-stone-100 pt-4"><button type="button" onClick={()=>setEditing(null)} className="rounded-xl border border-stone-200 px-4 py-2.5 text-sm">Cancel</button><button disabled={saving} className="rounded-xl bg-orange-600 px-4 py-2.5 text-sm font-semibold text-white">{saving?'Saving…':'Save changes'}</button></div>
    </form></section></div>}

    {statusProduct&&<div className="fixed inset-0 z-50 flex items-center justify-center bg-stone-950/40 p-4"><section role="dialog" aria-modal="true" className="w-full max-w-md rounded-2xl bg-white p-5 shadow-2xl"><div className="flex items-center justify-between"><h3 className="text-lg font-semibold">Change product status</h3><button onClick={()=>setStatusProduct(null)} className="rounded-lg p-2 text-stone-400"><X size={18}/></button></div><p className="mt-2 text-sm text-stone-500">{statusProduct.product_code} · {statusProduct.product_name}</p><form onSubmit={submitStatus} className="mt-4 space-y-4"><label className="block text-sm font-medium">New status<select value={newStatus} onChange={e=>setNewStatus(e.target.value)} className="mt-1.5 w-full rounded-xl border border-stone-200 bg-white px-3 py-2.5"><option value="INACTIVE">Inactive</option><option value="DISCONTINUED">Discontinued</option><option value="ARCHIVED">Archived</option></select></label><label className="block text-sm font-medium">Reason *<textarea required rows={3} value={statusReason} onChange={e=>setStatusReason(e.target.value)} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal"/></label>{formError&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700">{formError}</p>}<div className="flex justify-end gap-2"><button type="button" onClick={()=>setStatusProduct(null)} className="rounded-xl border border-stone-200 px-4 py-2.5 text-sm">Cancel</button><button disabled={saving} className="rounded-xl bg-stone-900 px-4 py-2.5 text-sm font-semibold text-white">{saving?'Saving…':'Confirm status'}</button></div></form></section></div>}
  </div>;
}
