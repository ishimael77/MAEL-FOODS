import { useCallback, useEffect, useMemo, useState } from 'react';
import type { FormEvent } from 'react';
import type { SupabaseClient } from '@supabase/supabase-js';

type Row = Record<string, any>;
type Props = { supabase: SupabaseClient; permissions: string[] };
const field = 'mt-1 w-full rounded-lg border border-stone-200 bg-white px-3 py-2 text-sm';
const label = 'block text-xs font-semibold text-stone-600';
const fmt = (n: unknown) => Number(n || 0).toLocaleString(undefined, { maximumFractionDigits: 3 });
const newInspectionLine = (line: Row) => ({ goods_receipt_line_id: line.goods_receipt_line_id, description: line.description, remaining: Math.max(0, Number(line.received_quantity) - Number(line.inspected_quantity || 0)), inspected: '', accepted: '', conditional: '0', rejected: '0', quarantined: '0', result: 'PASS', observations: '' });

export default function ProcurementQualityControl({ supabase, permissions }: Props) {
  const canRead = permissions.includes('procurement.quality.read') || permissions.includes('procurement.quality.inspect') || permissions.includes('procurement.quality.recommend') || permissions.includes('procurement.quality.disposition');
  const canInspect = permissions.includes('procurement.quality.inspect');
  const canReview = permissions.includes('procurement.quality.read');
  const canRecommend = permissions.includes('procurement.quality.recommend');
  const canAuthorise = permissions.includes('procurement.quality.disposition');
  const canApply = permissions.includes('inventory.movements.post');
  const [workspace, setWorkspace] = useState<{ receipts: Row[]; inspections: Row[]; locations: Row[] }>({ receipts: [], inspections: [], locations: [] });
  const [inspectors, setInspectors] = useState<Row[]>([]);
  const [loading, setLoading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [receipt, setReceipt] = useState<Row | null>(null);
  const [inspector, setInspector] = useState('');
  const [inspectionNotes, setInspectionNotes] = useState('');
  const [inspectionLines, setInspectionLines] = useState<Row[]>([]);
  const [reviewTarget, setReviewTarget] = useState<Row | null>(null);
  const [reviewDecision, setReviewDecision] = useState('APPROVED');
  const [reviewNotes, setReviewNotes] = useState('');
  const [dispositionTarget, setDispositionTarget] = useState<Row | null>(null);
  const [dispositionType, setDispositionType] = useState('ACCEPT');
  const [dispositionQty, setDispositionQty] = useState('');
  const [dispositionReason, setDispositionReason] = useState('');
  const [authoriseTarget, setAuthoriseTarget] = useState<Row | null>(null);
  const [authoriseDecision, setAuthoriseDecision] = useState('AUTHORISE');
  const [authoriseNote, setAuthoriseNote] = useState('');
  const [applyTarget, setApplyTarget] = useState<Row | null>(null);
  const [destination, setDestination] = useState('');

  const load = useCallback(async () => {
    if (!canRead) return;
    setLoading(true); setError('');
    const r = await supabase.rpc('list_quality_workspace');
    if (r.error) setError(r.error.message);
    else setWorkspace({ receipts: r.data?.receipts || [], inspections: r.data?.inspections || [], locations: r.data?.locations || [] });
    setLoading(false);
  }, [supabase, canRead]);
  useEffect(() => { void load(); }, [load]);
  useEffect(() => {
    if (!canInspect) return;
    void supabase.rpc('list_quality_inspectors').then(r => {
      if (r.error) setError(v => v || r.error.message);
      else setInspectors(Array.isArray(r.data) ? r.data : []);
    });
  }, [supabase, canInspect]);

  const openInspection = (r: Row) => {
    setReceipt(r); setInspector(''); setInspectionNotes('');
    setInspectionLines((r.lines || []).filter((l: Row) => Number(l.received_quantity) > Number(l.inspected_quantity || 0)).map(newInspectionLine));
  };
  const patchInspection = (id: string, patch: Row) => setInspectionLines(v => v.map(l => l.goods_receipt_line_id === id ? { ...l, ...patch } : l));
  const submitInspection = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    if (!receipt) return;
    const lines = inspectionLines.filter(l => Number(l.inspected) > 0);
    if (!lines.length || lines.some(l => Number(l.inspected) > l.remaining || Number(l.accepted) + Number(l.conditional) + Number(l.rejected) + Number(l.quarantined) !== Number(l.inspected))) {
      setError('Each inspected quantity must be within the uninspected balance, and accepted + conditional + rejected + quarantined quantities must equal inspected quantity.'); return;
    }
    setBusy(true); setError(''); setNotice('');
    const r = await supabase.rpc('create_quality_inspection', { p_goods_receipt_id: receipt.goods_receipt_id, p_inspector_id: inspector, p_lines: lines.map(l => ({ goods_receipt_line_id: l.goods_receipt_line_id, inspected_quantity: Number(l.inspected), accepted_quantity: Number(l.accepted || 0), conditionally_accepted_quantity: Number(l.conditional || 0), rejected_quantity: Number(l.rejected || 0), quarantined_quantity: Number(l.quarantined || 0), quality_result: l.result, observations: l.observations || null })), p_observations: inspectionNotes || null });
    if (r.error) setError(r.error.message);
    else { setNotice('Inspection submitted for independent review. Goods remain unavailable until authorised disposition and stock posting.'); setReceipt(null); await load(); }
    setBusy(false);
  };
  const submitReview = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault(); if (!reviewTarget) return;
    setBusy(true); setError(''); setNotice('');
    const r = await supabase.rpc('review_quality_inspection', { p_quality_inspection_id: reviewTarget.quality_inspection_id, p_decision: reviewDecision, p_review_notes: reviewNotes.trim() });
    if (r.error) setError(r.error.message); else { setNotice('Quality inspection review recorded.'); setReviewTarget(null); setReviewNotes(''); await load(); }
    setBusy(false);
  };
  const submitDisposition = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault(); if (!dispositionTarget) return;
    setBusy(true); setError(''); setNotice('');
    const r = await supabase.rpc('recommend_quality_disposition', { p_inspection_line_id: dispositionTarget.inspection_line_id, p_disposition_type: dispositionType, p_quantity: Number(dispositionQty), p_reason: dispositionReason.trim() });
    if (r.error) setError(r.error.message); else { setNotice('Disposition recommendation recorded for independent authorisation.'); setDispositionTarget(null); setDispositionQty(''); setDispositionReason(''); await load(); }
    setBusy(false);
  };
  const submitAuthorisation = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault(); if (!authoriseTarget) return;
    setBusy(true); setError(''); setNotice('');
    const r = await supabase.rpc('authorise_quality_disposition', { p_quality_disposition_id: authoriseTarget.quality_disposition_id, p_decision: authoriseDecision, p_note: authoriseNote.trim() });
    if (r.error) setError(r.error.message); else { setNotice('Disposition decision recorded. Authorisation alone does not post stock.'); setAuthoriseTarget(null); setAuthoriseNote(''); await load(); }
    setBusy(false);
  };
  const submitApply = async (e: FormEvent<HTMLFormElement>) => {
    e.preventDefault(); if (!applyTarget) return;
    setBusy(true); setError(''); setNotice('');
    const r = await supabase.rpc('apply_authorised_quality_disposition', { p_quality_disposition_id: applyTarget.quality_disposition_id, p_destination_storage_location_id: destination, p_idempotency_key: crypto.randomUUID() });
    if (r.error) setError(r.error.message); else { setNotice('Authorised accepted quantity posted to saleable inventory. Existing order-allocation rules apply.'); setApplyTarget(null); setDestination(''); await load(); }
    setBusy(false);
  };
  const pendingInspections = useMemo(() => workspace.inspections.filter(q => q.review_status === 'PENDING_REVIEW'), [workspace.inspections]);
  if (!canRead) return null;

  return <section className="space-y-4 rounded-xl border bg-white p-4">
    <div className="flex flex-wrap items-center justify-between gap-3"><div><p className="text-xs font-bold tracking-widest text-orange-600">QUALITY ASSURANCE</p><h3 className="mt-1 text-lg font-semibold">Goods inspection & disposition</h3><p className="mt-1 text-xs text-stone-500">Separate inspection, review, disposition authorisation and stock posting controls.</p></div><button onClick={() => void load()} className="rounded-lg border px-3 py-2 text-xs">Refresh quality</button></div>
    {error && <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-700">{error}</p>}
    {notice && <p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</p>}
    {loading ? <p className="p-6 text-center text-sm text-stone-400">Loading quality records…</p> : <>
      {canInspect && <div className="rounded-lg border p-3"><div className="flex items-center justify-between gap-3"><div><h4 className="font-semibold text-sm">Receipts awaiting inspection</h4><p className="text-xs text-stone-500">Choose a different active inspector; the submitting officer cannot inspect or review their own work.</p></div><span className="text-xs text-stone-500">{workspace.receipts.length} receipts</span></div>
        <div className="mt-3 space-y-2">{workspace.receipts.filter(r => (r.lines || []).some((l: Row) => Number(l.received_quantity) > Number(l.inspected_quantity || 0))).map(r => <div key={r.goods_receipt_id} className="flex flex-wrap items-center justify-between gap-3 rounded-lg bg-stone-50 p-3"><div><p className="text-sm font-semibold">{r.goods_receipt_number}</p><p className="text-xs text-stone-500">{r.warehouse_name || 'Warehouse'} · {new Date(r.received_at).toLocaleDateString()}</p></div><button onClick={() => openInspection(r)} className="rounded-lg border bg-white px-3 py-2 text-xs font-semibold">Inspect receipt</button></div>)}
        {!workspace.receipts.some(r => (r.lines || []).some((l: Row) => Number(l.received_quantity) > Number(l.inspected_quantity || 0))) && <p className="py-3 text-xs text-stone-400">No received quantities are awaiting inspection.</p>}</div></div>}
      <div className="rounded-lg border p-3"><h4 className="font-semibold text-sm">Inspection register</h4><div className="mt-3 space-y-3">{workspace.inspections.map(q => <article key={q.quality_inspection_id} className="rounded-lg border p-3"><div className="flex flex-wrap items-start justify-between gap-2"><div><p className="text-sm font-semibold">{q.inspection_number}</p><p className="text-xs text-stone-500">{q.inspection_status} · Review: {q.review_status}</p></div>{canReview && q.review_status === 'PENDING_REVIEW' && <button onClick={() => { setReviewTarget(q); setReviewDecision('APPROVED'); setReviewNotes(''); }} className="rounded border px-3 py-1.5 text-xs">Review</button>}</div>
        <div className="mt-2 space-y-2">{(q.lines || []).map((l: Row) => <div key={l.inspection_line_id} className="rounded bg-stone-50 p-2"><div className="flex flex-wrap justify-between gap-2 text-xs"><span>Inspected {fmt(l.inspected_quantity)} · Accepted {fmt(l.accepted_quantity)} · Conditional {fmt(l.conditionally_accepted_quantity)} · Rejected {fmt(l.rejected_quantity)} · Quarantined {fmt(l.quarantined_quantity)}</span><strong>{l.quality_result}</strong></div>
          {canRecommend && q.review_status === 'APPROVED' && <button onClick={() => { setDispositionTarget(l); setDispositionType('ACCEPT'); setDispositionQty(''); setDispositionReason(''); }} className="mt-2 rounded border bg-white px-2 py-1 text-xs">Recommend disposition</button>}
          {(l.dispositions || []).map((d: Row) => <div key={d.quality_disposition_id} className="mt-2 flex flex-wrap items-center justify-between gap-2 border-t pt-2 text-xs"><span>{d.disposition_type} · {fmt(d.disposition_quantity)} · {d.disposition_status}</span><div className="flex gap-1">{canAuthorise && d.disposition_status === 'PENDING' && <button onClick={() => { setAuthoriseTarget(d); setAuthoriseDecision('AUTHORISE'); setAuthoriseNote(''); }} className="rounded border bg-white px-2 py-1">Decide</button>}{canApply && d.disposition_type === 'ACCEPT' && d.disposition_status === 'AUTHORISED' && <button onClick={() => { setApplyTarget({ ...d, warehouse_id: q.warehouse_id }); setDestination(''); }} className="rounded bg-orange-600 px-2 py-1 text-white">Post stock</button>}</div></div>)}
        </div>)}</div></article>)}
        {!workspace.inspections.length && <p className="py-3 text-xs text-stone-400">No inspections recorded.</p>}</div></div>
    </>}
    {receipt && <div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-black/40 p-3"><form onSubmit={submitInspection} className="my-auto w-full max-w-4xl space-y-4 rounded-2xl bg-white p-5 shadow-xl"><div className="flex justify-between"><div><h3 className="text-lg font-semibold">Inspect {receipt.goods_receipt_number}</h3><p className="text-xs text-stone-500">Classify every inspected quantity; totals must reconcile exactly.</p></div><button type="button" onClick={() => setReceipt(null)} className="rounded border px-3 py-2 text-sm">Close</button></div>
      <label className={label}>Independent inspector<select required value={inspector} onChange={e => setInspector(e.target.value)} className={field}><option value="">Select inspector</option>{inspectors.map(p => <option key={p.user_id} value={p.user_id}>{p.display_name}</option>)}</select></label>
      {inspectionLines.map(l => <div key={l.goods_receipt_line_id} className="space-y-2 rounded-lg border p-3"><div className="flex justify-between gap-3 text-sm"><strong>{l.description}</strong><span className="text-xs text-stone-500">Uninspected {fmt(l.remaining)}</span></div><div className="grid gap-2 sm:grid-cols-3"><label className={label}>Inspected<input type="number" min="0" max={l.remaining} step="any" value={l.inspected} onChange={e => patchInspection(l.goods_receipt_line_id,{ inspected:e.target.value })} className={field}/></label><label className={label}>Accepted<input type="number" min="0" step="any" value={l.accepted} onChange={e => patchInspection(l.goods_receipt_line_id,{ accepted:e.target.value })} className={field}/></label><label className={label}>Conditional<input type="number" min="0" step="any" value={l.conditional} onChange={e => patchInspection(l.goods_receipt_line_id,{ conditional:e.target.value })} className={field}/></label><label className={label}>Rejected<input type="number" min="0" step="any" value={l.rejected} onChange={e => patchInspection(l.goods_receipt_line_id,{ rejected:e.target.value })} className={field}/></label><label className={label}>Quarantined<input type="number" min="0" step="any" value={l.quarantined} onChange={e => patchInspection(l.goods_receipt_line_id,{ quarantined:e.target.value })} className={field}/></label><label className={label}>Result<select value={l.result} onChange={e => patchInspection(l.goods_receipt_line_id,{ result:e.target.value })} className={field}>{['PASS','CONDITIONAL_PASS','FAIL','QUARANTINE','PARTIAL'].map(v => <option key={v}>{v}</option>)}</select></label></div><label className={label}>Line observations<input value={l.observations} onChange={e => patchInspection(l.goods_receipt_line_id,{ observations:e.target.value })} className={field}/></label></div>)}
      <label className={label}>Inspection notes<textarea value={inspectionNotes} onChange={e => setInspectionNotes(e.target.value)} className={field}/></label><div className="flex justify-end gap-2"><button type="button" onClick={() => setReceipt(null)} className="rounded border px-3 py-2 text-sm">Cancel</button><button disabled={busy || !inspector || !inspectionLines.some(l => Number(l.inspected) > 0)} className="rounded bg-orange-600 px-4 py-2 text-sm text-white">Submit for independent review</button></div></form></div>}
    {reviewTarget && <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-3"><form onSubmit={submitReview} className="w-full max-w-md space-y-3 rounded-2xl bg-white p-5"><h3 className="font-semibold">Review {reviewTarget.inspection_number}</h3><label className={label}>Decision<select value={reviewDecision} onChange={e => setReviewDecision(e.target.value)} className={field}><option value="APPROVED">Approve inspection</option><option value="RETURNED_FOR_REWORK">Return for rework</option></select></label><label className={label}>Review notes (required)<textarea required minLength={5} value={reviewNotes} onChange={e => setReviewNotes(e.target.value)} className={field}/></label><div className="flex justify-end gap-2"><button type="button" onClick={() => setReviewTarget(null)} className="rounded border px-3 py-2 text-sm">Cancel</button><button disabled={busy || reviewNotes.trim().length < 5} className="rounded bg-orange-600 px-4 py-2 text-sm text-white">Save review</button></div></form></div>}
    {dispositionTarget && <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-3"><form onSubmit={submitDisposition} className="w-full max-w-md space-y-3 rounded-2xl bg-white p-5"><h3 className="font-semibold">Recommend disposition</h3><label className={label}>Disposition<select value={dispositionType} onChange={e => setDispositionType(e.target.value)} className={field}>{['ACCEPT','CONDITIONAL_ACCEPT','REJECT','QUARANTINE','RETURN_TO_SUPPLIER','REWORK'].map(v => <option key={v}>{v}</option>)}</select></label><label className={label}>Quantity<input required type="number" min="0.000001" step="any" value={dispositionQty} onChange={e => setDispositionQty(e.target.value)} className={field}/></label><label className={label}>Reason<textarea required minLength={5} value={dispositionReason} onChange={e => setDispositionReason(e.target.value)} className={field}/></label><div className="flex justify-end gap-2"><button type="button" onClick={() => setDispositionTarget(null)} className="rounded border px-3 py-2 text-sm">Cancel</button><button disabled={busy || Number(dispositionQty) <= 0 || dispositionReason.trim().length < 5} className="rounded bg-orange-600 px-4 py-2 text-sm text-white">Submit recommendation</button></div></form></div>}
    {authoriseTarget && <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-3"><form onSubmit={submitAuthorisation} className="w-full max-w-md space-y-3 rounded-2xl bg-white p-5"><h3 className="font-semibold">Authorise disposition</h3><label className={label}>Decision<select value={authoriseDecision} onChange={e => setAuthoriseDecision(e.target.value)} className={field}><option value="AUTHORISE">Authorise</option><option value="REJECT">Reject</option></select></label><label className={label}>Decision note<textarea required minLength={5} value={authoriseNote} onChange={e => setAuthoriseNote(e.target.value)} className={field}/></label><div className="flex justify-end gap-2"><button type="button" onClick={() => setAuthoriseTarget(null)} className="rounded border px-3 py-2 text-sm">Cancel</button><button disabled={busy || authoriseNote.trim().length < 5} className="rounded bg-orange-600 px-4 py-2 text-sm text-white">Record decision</button></div></form></div>}
    {applyTarget && <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-3"><form onSubmit={submitApply} className="w-full max-w-md space-y-3 rounded-2xl bg-white p-5"><h3 className="font-semibold">Post accepted stock</h3><p className="text-xs text-stone-500">Only active saleable locations in the original receiving warehouse are valid. The database enforces this and prevents self-approval.</p><label className={label}>Destination storage location<select required value={destination} onChange={e => setDestination(e.target.value)} className={field}><option value="">Select saleable location</option>{workspace.locations.filter(l => l.warehouse_id === applyTarget.warehouse_id).map(l => <option key={l.storage_location_id} value={l.storage_location_id}>{l.location_code} · {l.location_name}</option>)}</select></label><div className="flex justify-end gap-2"><button type="button" onClick={() => setApplyTarget(null)} className="rounded border px-3 py-2 text-sm">Cancel</button><button disabled={busy || !destination} className="rounded bg-orange-600 px-4 py-2 text-sm text-white">Post inventory movement</button></div></form></div>}
  </section>;
}
