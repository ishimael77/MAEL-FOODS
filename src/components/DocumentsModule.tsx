import {useCallback,useEffect,useMemo,useRef,useState} from 'react';
import type {ChangeEvent,FormEvent} from 'react';
import type {SupabaseClient} from '@supabase/supabase-js';
import {Download,FileText,RefreshCw,ShieldCheck,Trash2,Upload} from 'lucide-react';

type Row={document_id:string;title:string;category:string;description:string|null;file_name:string;storage_path:string;mime_type:string;file_size_bytes:number;uploaded_by:string;created_at:string};
type Props={supabase:SupabaseClient;permissions:string[]};
const CATEGORIES=[['REPORT','Reports'],['POLICY','Policies & procedures'],['CONTRACT','Contracts & agreements'],['FINANCE','Finance'],['PROCUREMENT','Procurement'],['OPERATIONS','Operations'],['PEOPLE','People & HR'],['LEGAL','Legal & compliance'],['OTHER','Other documents']];
const MAX_BYTES=25*1024*1024;
const ACCEPT='.pdf,.jpg,.jpeg,.png,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.csv,.txt';
const formatSize=(n:number)=>n<1024*1024?`${(n/1024).toFixed(0)} KB`:`${(n/1024/1024).toFixed(2)} MB`;
export default function DocumentsModule({supabase,permissions}:Props){
 const [rows,setRows]=useState<Row[]>([]),[loading,setLoading]=useState(true),[error,setError]=useState(''),[notice,setNotice]=useState(''),[search,setSearch]=useState(''),[categoryFilter,setCategoryFilter]=useState('ALL'),[busy,setBusy]=useState(false),[downloading,setDownloading]=useState('');
 const [title,setTitle]=useState(''),[category,setCategory]=useState('REPORT'),[description,setDescription]=useState(''),[file,setFile]=useState<File|null>(null);
 const fileInput=useRef<HTMLInputElement>(null);
 const canRead=permissions.includes('documents.files.read');
 const canUpload=permissions.includes('documents.files.upload');
 const canManage=permissions.includes('documents.files.manage');
 const load=useCallback(async()=>{setLoading(true);setError('');const r=await supabase.from('company_documents').select('*').order('created_at',{ascending:false});if(r.error)setError(r.error.message);else setRows((r.data||[]) as Row[]);setLoading(false)},[supabase]);
 useEffect(()=>{if(canRead)void load();else setLoading(false)},[canRead,load]);
 const filtered=useMemo(()=>rows.filter(x=>(categoryFilter==='ALL'||x.category===categoryFilter)&&[x.title,x.category,x.description,x.file_name].join(' ').toLowerCase().includes(search.toLowerCase())),[rows,categoryFilter,search]);
 function chooseFile(e:ChangeEvent<HTMLInputElement>){const next=e.target.files?.[0]||null;setFile(next);if(next&&!title.trim())setTitle(next.name.replace(/\.[^.]+$/,'').replace(/[_-]+/g,' '));}
 async function upload(event:FormEvent<HTMLFormElement>){
  event.preventDefault();if(!file||!title.trim())return;
  if(file.size>MAX_BYTES){setError('File exceeds the 25 MB limit.');return;}
  setBusy(true);setError('');setNotice('');
  const safeName=file.name.replace(/[^a-zA-Z0-9._-]/g,'_');
  const path=`shared/${crypto.randomUUID()}/${safeName}`;
  const uploaded=await supabase.storage.from('company-documents').upload(path,file,{contentType:file.type||'application/octet-stream',upsert:false});
  if(uploaded.error){setError(uploaded.error.message);setBusy(false);return;}
  const user=await supabase.auth.getUser();
  if(user.error||!user.data.user){await supabase.storage.from('company-documents').remove([path]);setError(user.error?.message||'Your session could not be verified.');setBusy(false);return;}
  const saved=await supabase.from('company_documents').insert({title:title.trim(),category,description:description.trim()||null,file_name:file.name,storage_path:path,mime_type:file.type||'application/octet-stream',file_size_bytes:file.size,uploaded_by:user.data.user.id}).select('*').single();
  if(saved.error){await supabase.storage.from('company-documents').remove([path]);setError(saved.error.message);setBusy(false);return;}
  setRows(v=>[saved.data as Row,...v]);setTitle('');setDescription('');setFile(null);if(fileInput.current)fileInput.current.value='';setNotice('Document uploaded and securely stored.');setBusy(false);
 }
 async function download(row:Row){
  setDownloading(row.document_id);setError('');
  const result=await supabase.storage.from('company-documents').createSignedUrl(row.storage_path,60,{download:row.file_name});
  if(result.error)setError(result.error.message);else if(result.data?.signedUrl)window.location.assign(result.data.signedUrl);
  setDownloading('');
 }
 async function remove(row:Row){
  if(!window.confirm(`Delete "${row.title}" and its stored file? This cannot be undone.`))return;
  setBusy(true);setError('');
  const deleted=await supabase.from('company_documents').delete().eq('document_id',row.document_id);
  if(deleted.error){setError(deleted.error.message);setBusy(false);return;}
  const storage=await supabase.storage.from('company-documents').remove([row.storage_path]);
  setRows(v=>v.filter(x=>x.document_id!==row.document_id));
  if(storage.error)setError(`Document record deleted, but the storage file needs administrator cleanup: ${storage.error.message}`);
  else setNotice('Document and stored file deleted.');
  setBusy(false);
 }
 if(!canRead&&!canUpload)return <div className="rounded-xl border bg-white p-6 text-sm text-red-700">Access denied: company document access is not assigned to this role.</div>;
 return <div className="space-y-5">
  <header className="flex flex-wrap items-end justify-between gap-3"><div><p className="text-xs font-bold tracking-widest text-orange-600">CONTROLLED COMPANY RECORDS</p><h2 className="mt-2 text-2xl font-semibold">Documents & files</h2><p className="mt-1 text-sm text-stone-500">Upload, organise, search and download company reports and business documents.</p></div><button onClick={()=>void load()} disabled={!canRead||loading} className="flex items-center gap-2 rounded-lg border bg-white px-3 py-2 text-sm disabled:opacity-50"><RefreshCw size={15}/>Refresh</button></header>
  {error&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700">{error}</p>}
  {notice&&<p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p>}
  <div className="grid gap-3 sm:grid-cols-3"><div className="rounded-xl border bg-white p-4"><p className="text-xs text-stone-500">Company documents</p><p className="mt-1 text-2xl font-semibold">{rows.length}</p></div><div className="rounded-xl border bg-white p-4"><p className="text-xs text-stone-500">Reports</p><p className="mt-1 text-2xl font-semibold">{rows.filter(x=>x.category==='REPORT').length}</p></div><div className="rounded-xl border bg-white p-4"><p className="text-xs text-stone-500">Storage used</p><p className="mt-1 text-2xl font-semibold">{formatSize(rows.reduce((n,x)=>n+x.file_size_bytes,0))}</p></div></div>
  {canUpload&&<form onSubmit={upload} className="rounded-xl border bg-white p-5"><div className="flex items-center gap-2"><Upload size={18} className="text-orange-600"/><h3 className="font-semibold">Upload a document</h3></div><p className="mt-1 text-xs text-stone-500">PDF, Word, Excel, PowerPoint, CSV, text and image files. Maximum 25 MB per file.</p>
   <div className="mt-4 grid gap-3 md:grid-cols-2"><label className="text-xs font-medium text-stone-600">Document title<input required maxLength={180} value={title} onChange={e=>setTitle(e.target.value)} placeholder="e.g. Monthly sales report — December" className="mt-1.5 w-full rounded-lg border px-3 py-2.5 text-sm"/></label><label className="text-xs font-medium text-stone-600">Category<select value={category} onChange={e=>setCategory(e.target.value)} className="mt-1.5 w-full rounded-lg border bg-white px-3 py-2.5 text-sm">{CATEGORIES.map(x=><option key={x[0]} value={x[0]}>{x[1]}</option>)}</select></label><label className="text-xs font-medium text-stone-600 md:col-span-2">Description (optional)<textarea rows={2} maxLength={1000} value={description} onChange={e=>setDescription(e.target.value)} placeholder="What does this document contain?" className="mt-1.5 w-full rounded-lg border px-3 py-2.5 text-sm"/></label><label className="text-xs font-medium text-stone-600 md:col-span-2">Choose file<input ref={fileInput} required type="file" accept={ACCEPT} onChange={chooseFile} className="mt-1.5 block w-full rounded-lg border border-dashed bg-stone-50 px-3 py-3 text-sm file:mr-3 file:rounded-md file:border-0 file:bg-orange-50 file:px-3 file:py-2 file:text-xs file:font-semibold file:text-orange-700"/></label></div>
   {file&&<p className="mt-2 text-xs text-stone-500">Selected: {file.name} · {formatSize(file.size)}</p>}
   <button disabled={busy||!file||!title.trim()} className="mt-4 inline-flex items-center gap-2 rounded-lg bg-orange-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-orange-700 disabled:opacity-50"><Upload size={15}/>{busy?'Uploading…':'Upload securely'}</button>
  </form>}
  {canRead&&<section className="overflow-hidden rounded-xl border bg-white"><div className="flex flex-wrap items-center justify-between gap-3 border-b p-4"><div><h3 className="font-semibold">Company document library</h3><p className="mt-1 text-xs text-stone-500">Only staff with document permissions can access these files.</p></div><div className="flex flex-wrap gap-2"><input value={search} onChange={e=>setSearch(e.target.value)} placeholder="Search documents" className="min-w-40 rounded-lg border px-3 py-2 text-sm"/><select value={categoryFilter} onChange={e=>setCategoryFilter(e.target.value)} className="rounded-lg border bg-white px-3 py-2 text-sm"><option value="ALL">All categories</option>{CATEGORIES.map(x=><option key={x[0]} value={x[0]}>{x[1]}</option>)}</select></div></div>
   {loading?<p className="p-10 text-center text-sm text-stone-400">Loading document library…</p>:<div className="overflow-x-auto"><table className="w-full min-w-[760px] text-left text-sm"><thead className="bg-stone-50 text-xs text-stone-500"><tr><th className="px-4 py-3">Document</th><th className="px-4 py-3">Category</th><th className="px-4 py-3">File</th><th className="px-4 py-3">Uploaded</th><th className="px-4 py-3">Actions</th></tr></thead><tbody className="divide-y">{filtered.map(row=><tr key={row.document_id}><td className="px-4 py-3"><div className="flex items-start gap-2"><FileText size={17} className="mt-0.5 shrink-0 text-orange-600"/><div><p className="font-medium">{row.title}</p>{row.description&&<p className="mt-0.5 max-w-sm text-xs text-stone-500">{row.description}</p>}</div></div></td><td className="px-4 py-3">{CATEGORIES.find(x=>x[0]===row.category)?.[1]||row.category}</td><td className="px-4 py-3"><p className="max-w-52 truncate text-xs">{row.file_name}</p><p className="mt-1 text-[11px] text-stone-400">{formatSize(row.file_size_bytes)}</p></td><td className="px-4 py-3 text-xs text-stone-500">{new Date(row.created_at).toLocaleDateString()}</td><td className="px-4 py-3"><div className="flex gap-2"><button onClick={()=>void download(row)} disabled={downloading===row.document_id||busy} className="inline-flex items-center gap-1 rounded-lg border px-2.5 py-1.5 text-xs font-medium hover:bg-stone-50 disabled:opacity-50"><Download size={13}/>{downloading===row.document_id?'Preparing…':'Download'}</button>{canManage&&<button onClick={()=>void remove(row)} disabled={busy} aria-label={`Delete ${row.title}`} className="rounded-lg border border-red-200 px-2.5 py-1.5 text-red-600 hover:bg-red-50 disabled:opacity-50"><Trash2 size={13}/></button>}</div></td></tr>)}</tbody></table>{!filtered.length&&<p className="p-8 text-center text-sm text-stone-400">{rows.length?'No documents match your search.':'No company documents uploaded yet.'}</p>}</div>}
  </section>}
  <div className="flex items-start gap-3 rounded-xl border bg-stone-50 p-4 text-xs leading-5 text-stone-500"><ShieldCheck size={16} className="mt-0.5 shrink-0 text-emerald-700"/><p>Company files are stored in a private bucket, not public links. Downloads use short-lived signed URLs. Upload, read and delete actions are controlled by separate role permissions.</p></div>
 </div>;
}
