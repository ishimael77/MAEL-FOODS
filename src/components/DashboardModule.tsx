import { useCallback, useEffect, useState } from 'react';
import type { SupabaseClient } from '@supabase/supabase-js';
import type { ReactNode } from 'react';
import { Activity, AlertTriangle, Boxes, ClipboardList, RefreshCw, ShieldCheck, ShoppingCart, Truck, Wallet } from 'lucide-react';

type Row = Record<string, any>;
type Props = { supabase: SupabaseClient; permissions: string[] };
type Source = { data: Row | null; error: string; loading: boolean };
type DashboardContext = { tier: string; role_label: string; role_codes: string[]; department_id: string | null; department_name: string | null; department_assigned: boolean };
const count = (items: unknown) => Array.isArray(items) ? items.length : 0;

function Metric({ label, value, detail, icon: Icon }: { label: string; value: string | number; detail: string; icon: typeof Activity }) {
  return <article className="rounded-xl border border-stone-200 bg-white p-4">
    <div className="flex items-center justify-between gap-3"><p className="text-xs font-medium text-stone-500">{label}</p><span className="grid h-9 w-9 place-items-center rounded-lg bg-orange-50 text-orange-700"><Icon size={17}/></span></div>
    <p className="mt-3 text-2xl font-semibold tabular-nums text-stone-900">{value}</p>
    <p className="mt-1 text-xs text-stone-500">{detail}</p>
  </article>;
}
function Panel({ title, subtitle, children }: { title: string; subtitle: string; children: ReactNode }) {
  return <section className="rounded-xl border border-stone-200 bg-white p-5"><div className="mb-4"><h3 className="font-semibold text-stone-900">{title}</h3><p className="mt-1 text-xs text-stone-500">{subtitle}</p></div>{children}</section>;
}
function StatusList({ items, emptyText }: { items: Row[]; emptyText: string }) {
  if (!items.length) return <p className="text-sm text-stone-400">{emptyText}</p>;
  const grouped = items.reduce((acc: Record<string, number>, item) => { const key = String(item.order_status || item.requisition_status || item.dispatch_status || item.risk_status || item.status || 'UNSPECIFIED'); acc[key] = (acc[key] || 0) + 1; return acc; }, {});
  return <div className="space-y-2">{Object.entries(grouped).map(([key, value]) => <div key={key} className="flex items-center justify-between rounded-lg bg-stone-50 px-3 py-2 text-xs"><span className="text-stone-600">{key.replaceAll('_', ' ')}</span><strong className="tabular-nums text-stone-900">{value}</strong></div>)}</div>;
}
export default function DashboardModule({ supabase, permissions }: Props) {
  const [sources, setSources] = useState<Record<string, Source>>({});
  const [dashboardContext, setDashboardContext] = useState<DashboardContext | null>(null);
  const [boardSummary, setBoardSummary] = useState<Row | null>(null);
  const [loading, setLoading] = useState(false);
  const [lastUpdated, setLastUpdated] = useState<Date | null>(null);
  const [loadError, setLoadError] = useState('');

  const load = useCallback(async () => {
    setLoading(true);
    setLoadError('');
    setSources({});
    setBoardSummary(null);

    const contextResult = await supabase.rpc('get_my_dashboard_context');
    if (contextResult.error || !contextResult.data) {
      setDashboardContext(null);
      setLoadError(contextResult.error?.message || 'Your dashboard access profile could not be verified.');
      setLoading(false);
      return;
    }

    const context = contextResult.data as DashboardContext;
    setDashboardContext(context);

    if (context.tier === 'BOARD') {
      const summaryResult = await supabase.rpc('get_board_dashboard_summary');
      if (summaryResult.error) {
        setLoadError('The Board enterprise summary could not be loaded: ' + summaryResult.error.message);
      } else {
        setBoardSummary(summaryResult.data || {});
      }
    }

    // Department and officer views must not call company-wide workspace RPCs.
    // Their scoped KPI and assigned-task endpoints will be enabled after the
    // underlying records have reliable department/assignee ownership.
    if (['DEPARTMENT', 'OFFICER', 'NO_ROLE'].includes(context.tier)) {
      setLastUpdated(new Date());
      setLoading(false);
      return;
    }

    const can = (...codes: string[]) => codes.some(code => permissions.includes(code));
    const jobs = [
      { key: 'sales', rpc: 'list_sales_workspace', allowed: can('sales.orders.read', 'sales.quotations.read', 'sales.invoices.read', 'sales.payments.read') },
      { key: 'procurement', rpc: 'list_procurement_workspace', allowed: can('procurement.purchase_orders.read', 'procurement.purchase_requisitions.read') },
      { key: 'inventory', rpc: 'list_inventory_workspace', allowed: can('inventory.stock.read', 'inventory.movements.read') },
      { key: 'finance', rpc: 'list_finance_workspace', allowed: can('finance.reports.read', 'finance.journals.read', 'finance.reconciliation.read') },
      { key: 'logistics', rpc: 'list_logistics_workspace', allowed: can('logistics.dispatches.read', 'logistics.deliveries.read') },
      { key: 'governance', rpc: 'list_governance_workspace', allowed: can('governance.policies.read', 'governance.policies.manage', 'governance.policies.approve', 'governance.risks.read', 'governance.risks.manage', 'governance.approvals.read') },
    ];
    const permittedJobs = jobs.filter(job => job.allowed);
    const next: Record<string, Source> = {};
    await Promise.all(permittedJobs.map(async job => {
      const result = await supabase.rpc(job.rpc);
      next[job.key] = result.error
        ? { data: null, error: result.error.message, loading: false }
        : { data: result.data || {}, error: '', loading: false };
    }));
    setSources(next);
    setLastUpdated(new Date());
    if (Object.values(next).some(source => source.error)) setLoadError('One or more authorised data sources could not be loaded. Review the affected section below.');
    setLoading(false);
  }, [supabase, permissions.join('|')]);

  useEffect(() => { void load(); }, [load]);

  const data = (key: string) => sources[key]?.data;
  const salesOrders: Row[] = data('sales')?.orders || [];
  const quotations: Row[] = data('sales')?.quotations || [];
  const purchaseOrders: Row[] = data('procurement')?.purchase_orders || [];
  const requisitions: Row[] = data('procurement')?.requisitions || [];
  const stock: Row[] = data('inventory')?.stock || [];
  const dispatches: Row[] = data('logistics')?.dispatches || [];
  const risks: Row[] = data('governance')?.risks || [];
  const receivables: Row[] = data('finance')?.receivables || [];
  const payables: Row[] = data('finance')?.payables || [];
  const approvalRequests: Row[] = data('governance')?.approval_requests || [];
  const outstandingReceivables = receivables.filter(row => Number(row.outstanding_amount || 0) > 0);
  const outstandingPayables = payables.filter(row => Number(row.total_outstanding ?? row.undisputed_outstanding ?? 0) > 0);
  const openRisks = risks.filter(row => row.risk_status !== 'CLOSED');
  const pendingApprovals = approvalRequests.filter(row => row.request_status === 'PENDING');
  const warehouseCount = new Set(stock.map(row => row.warehouse_name).filter(Boolean)).size;
  const hasSources = Object.keys(sources).length > 0;

  return <div className="space-y-6">
    <header className="flex flex-wrap items-end justify-between gap-4">
      <div><p className="text-xs font-bold tracking-widest text-orange-600">{dashboardContext?.role_label?.toUpperCase() || 'STAFF DASHBOARD'}</p><h2 className="mt-2 text-2xl font-semibold tracking-tight">{dashboardContext?.tier === 'BOARD' ? 'Board oversight' : dashboardContext?.tier === 'AUDIT' ? 'Independent audit overview' : dashboardContext?.tier === 'PLATFORM_ADMIN' ? 'System administration overview' : 'Company overview'}</h2><p className="mt-1 text-sm text-stone-500">A live view limited to your verified role and permissions.</p></div>
      <div className="flex items-center gap-3"><p className="hidden text-xs text-stone-400 sm:block">{lastUpdated ? 'Updated ' + lastUpdated.toLocaleTimeString() : 'Not yet refreshed'}</p><button onClick={() => void load()} disabled={loading} className="flex items-center gap-2 rounded-lg border border-stone-200 bg-white px-3 py-2 text-sm font-medium disabled:opacity-50"><RefreshCw size={15} className={loading ? 'animate-spin' : ''}/>Refresh</button></div>
    </header>
    {loadError && <p role="alert" className="rounded-lg border border-amber-200 bg-amber-50 p-3 text-sm text-amber-800">{loadError}</p>}
    {dashboardContext?.tier === 'BOARD' && boardSummary && <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
      <Metric label="Sales orders" value={Number(boardSummary.sales_orders || 0)} detail="Enterprise-wide count" icon={ShoppingCart}/>
      <Metric label="Purchase orders" value={Number(boardSummary.purchase_orders || 0)} detail="Enterprise-wide count" icon={ClipboardList}/>
      <Metric label="Stock lines" value={Number(boardSummary.stock_lines || 0)} detail="Product/warehouse lines" icon={Boxes}/>
      <Metric label="Dispatch records" value={Number(boardSummary.dispatch_records || 0)} detail="Enterprise-wide count" icon={Truck}/>
      <Metric label="Outstanding customer invoices" value={Number(boardSummary.outstanding_customer_invoices || 0)} detail="Positive balances only" icon={Wallet}/>
      <Metric label="Outstanding supplier bills" value={Number(boardSummary.outstanding_supplier_bills || 0)} detail="Positive balances only" icon={Wallet}/>
      <Metric label="Open risks" value={Number(boardSummary.open_risks || 0)} detail="Excludes closed risks" icon={ShieldCheck}/>
      <Metric label="Pending approvals" value={Number(boardSummary.pending_approvals || 0)} detail="Awaiting a decision" icon={ClipboardList}/>
    </div>}
    {loading && !dashboardContext ? <div className="rounded-xl border bg-white p-10 text-center text-sm text-stone-500">Verifying your dashboard access…</div> : !dashboardContext ? <div className="rounded-xl border border-amber-200 bg-amber-50 p-8"><h3 className="font-semibold text-amber-900">Dashboard access could not be verified</h3><p className="mt-1 text-sm text-amber-800">The secure role-context service is unavailable. No company data has been loaded. Contact an authorised administrator.</p></div> : dashboardContext.tier === 'DEPARTMENT' ? <div className="rounded-xl border border-stone-200 bg-white p-8"><h3 className="font-semibold text-stone-900">Department performance workspace</h3><p className="mt-2 text-sm text-stone-600">{dashboardContext.department_name ? `Department: ${dashboardContext.department_name}` : 'No department is linked to your employee record yet.'}</p><p className="mt-3 text-sm text-stone-500">{dashboardContext.department_assigned ? 'Department-scoped KPI reporting is being connected to verified department ownership. Company-wide records are intentionally withheld from this view until that scoping is complete.' : 'Ask an authorised HR administrator to link your active employee record to the correct department. Department KPIs will remain unavailable until then.'}</p></div> : dashboardContext.tier === 'OFFICER' ? <div className="rounded-xl border border-stone-200 bg-white p-8"><h3 className="font-semibold text-stone-900">My work queue</h3><p className="mt-2 text-sm text-stone-600">{dashboardContext.department_name ? `Department: ${dashboardContext.department_name}` : 'Your department has not yet been linked.'}</p><p className="mt-3 text-sm text-stone-500">Only tasks assigned to your account will appear here. The assigned-task feed is not yet connected, so company-wide dashboards are withheld.</p></div> : dashboardContext.tier === 'NO_ROLE' ? <div className="rounded-xl border border-amber-200 bg-amber-50 p-8"><h3 className="font-semibold text-amber-900">No active staff role</h3><p className="mt-1 text-sm text-amber-800">An authorised administrator must assign and activate your staff role before dashboard information is available.</p></div> : !hasSources ? <div className="rounded-xl border bg-white p-8"><h3 className="font-semibold">No dashboard data permissions</h3><p className="mt-1 text-sm text-stone-500">Your verified role has no read permissions for the dashboard sources currently available.</p></div> : <>
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {data('sales') && <Metric label="Sales orders" value={count(salesOrders)} detail={count(quotations) + ' quotations recorded'} icon={ShoppingCart}/>}
        {data('procurement') && <Metric label="Purchase orders" value={count(purchaseOrders)} detail={count(requisitions) + ' requisitions recorded'} icon={ClipboardList}/>}
        {data('inventory') && <Metric label="Stock lines" value={count(stock)} detail={warehouseCount + ' warehouses represented'} icon={Boxes}/>}
        {data('finance') && <Metric label="Outstanding customer invoices" value={count(outstandingReceivables)} detail={count(receivables) + ' total invoices in register'} icon={Wallet}/>}
        {data('finance') && <Metric label="Outstanding supplier bills" value={count(outstandingPayables)} detail={count(payables) + ' total supplier bills in register'} icon={Wallet}/>}
        {data('logistics') && <Metric label="Dispatch records" value={count(dispatches)} detail="Dispatch register" icon={Truck}/>}
        {data('governance') && <Metric label="Open risks" value={count(openRisks)} detail={count(risks) + ' total registered risks'} icon={ShieldCheck}/>}
        {data('governance') && permissions.includes('governance.approvals.read') && <Metric label="Pending approvals" value={count(pendingApprovals)} detail={count(approvalRequests) + ' total approval requests'} icon={ClipboardList}/>}
      </div>
      <div className="grid gap-4 xl:grid-cols-2">
        {data('sales') && <Panel title="Sales pipeline" subtitle="Order status distribution"><StatusList items={salesOrders} emptyText="No sales orders have been recorded yet."/></Panel>}
        {data('procurement') && <Panel title="Procurement pipeline" subtitle="Purchase orders by current status"><StatusList items={purchaseOrders} emptyText="No purchase orders have been recorded yet."/></Panel>}
        {data('logistics') && <Panel title="Logistics activity" subtitle="Dispatch status distribution"><StatusList items={dispatches} emptyText="No dispatch records have been recorded yet."/></Panel>}
        {data('governance') && <Panel title="Risk register" subtitle="Current risk status distribution"><StatusList items={risks} emptyText="No risks have been registered."/></Panel>}
      </div>
      {Object.keys(sources).filter((key) => sources[key].error).map((key) => <p key={key} className="rounded-lg border border-red-100 bg-red-50 p-3 text-xs text-red-700">{key}: {sources[key].error}</p>)}
      <div className="flex items-start gap-3 rounded-xl border border-stone-200 bg-stone-50 p-4 text-xs leading-5 text-stone-500"><AlertTriangle size={16} className="mt-0.5 shrink-0 text-amber-600"/><p>Figures are read directly from authorised source modules. An empty register means no records were returned; it is not evidence that a workflow has passed end-to-end testing. Stock is counted by product/warehouse line; quantities in different measurement units are never combined. Financial records are counted, not combined across currencies.</p></div>
    </>}
  </div>;
}
