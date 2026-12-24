import { lazy, Suspense, useEffect, useState } from 'react';
import type { FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import {
  Activity, BarChart3, Boxes, Building2, ChevronDown, Handshake,
  ClipboardCheck, FileText, LayoutDashboard, LogOut, Menu, Package,
  Settings, ShieldCheck, ShoppingCart, Truck, Users, Wallet, X, Eye, EyeOff
} from 'lucide-react';
import { getSupabaseClient } from './lib/supabase';
import SetPassword from './components/SetPassword';
import { canAccessModule } from './lib/moduleAccess';
const OrganisationsModule = lazy(() => import('./components/OrganisationsModule'));
const ProductCatalogueModule = lazy(() => import('./components/ProductCatalogueModule'));
const SupplierProductPricingModule = lazy(() => import('./components/SupplierProductPricingModule'));
const ProcurementModule = lazy(() => import('./components/ProcurementModule'));
const InventoryModule = lazy(() => import('./components/InventoryModule'));
const SalesModule = lazy(() => import('./components/SalesModule'));
const FinanceModule = lazy(() => import('./components/FinanceModule'));
const LogisticsModule = lazy(() => import('./components/LogisticsModule'));
const GovernanceModule = lazy(() => import('./components/GovernanceModule'));
const PeopleModule = lazy(() => import('./components/PeopleOrganisationModule'));
const ReportsModule = lazy(() => import('./components/ReportsModule'));
const DocumentsModule = lazy(() => import('./components/DocumentsModule'));
const PartnershipsModule = lazy(() => import('./components/PartnershipsModule'));
const SettingsModule = lazy(() => import('./components/SettingsModule'));

type ModuleItem = {
  id: string;
  label: string;
  description: string;
  icon: typeof LayoutDashboard;
  group: string;
  state: 'foundation' | 'building';
};

const MODULES: ModuleItem[] = [
  { id: 'dashboard', label: 'Overview', description: 'Company-wide operating position', icon: LayoutDashboard, group: 'WORKSPACE', state: 'foundation' },
  { id: 'sales', label: 'Sales & Customers', description: 'Customers, quotations, orders and receivables', icon: ShoppingCart, group: 'COMMERCIAL', state: 'foundation' },
  { id: 'organisations', label: 'Organisations', description: 'Suppliers, customers, contacts and verification', icon: Building2, group: 'COMMERCIAL', state: 'foundation' },
  { id: 'partnerships', label: 'Partnerships', description: 'Strategic partners, due diligence and agreements', icon: Handshake, group: 'COMMERCIAL', state: 'foundation' },
  { id: 'catalogue', label: 'Product Catalogue', description: 'Products, categories, variants and handling rules', icon: Package, group: 'COMMERCIAL', state: 'foundation' },
  { id: 'supplier-pricing', label: 'Supplier Products & Pricing', description: 'Supplier capabilities, costs and price reviews', icon: ClipboardCheck, group: 'COMMERCIAL', state: 'foundation' },
  { id: 'procurement', label: 'Procurement', description: 'Suppliers, requisitions, purchase orders and bills', icon: ClipboardCheck, group: 'COMMERCIAL', state: 'foundation' },
  { id: 'inventory', label: 'Inventory & Warehouses', description: 'Lots, stock, reservations and valuation', icon: Boxes, group: 'OPERATIONS', state: 'foundation' },
  { id: 'logistics', label: 'Logistics', description: 'Dispatches, transport and proof of delivery', icon: Truck, group: 'OPERATIONS', state: 'foundation' },
  { id: 'finance', label: 'Finance', description: 'Cash, bank, payables, receivables and ledger', icon: Wallet, group: 'CONTROL', state: 'foundation' },
  { id: 'people', label: 'People & Organisation', description: 'Employees, departments and access assignments', icon: Users, group: 'CONTROL', state: 'foundation' },
  { id: 'governance', label: 'Governance & Risk', description: 'Approvals, delegated authority, risk and audit', icon: ShieldCheck, group: 'CONTROL', state: 'foundation' },
  { id: 'reports', label: 'Reports & Analytics', description: 'Management reporting and performance indicators', icon: BarChart3, group: 'INSIGHT', state: 'foundation' },
  { id: 'documents', label: 'Documents', description: 'Company reports, policies, contracts and secure files', icon: FileText, group: 'INSIGHT', state: 'foundation' },
  { id: 'settings', label: 'System Settings', description: 'Reference data and tax configuration', icon: Settings, group: 'ADMINISTRATION', state: 'foundation' },
];

const groups = ['WORKSPACE', 'COMMERCIAL', 'OPERATIONS', 'CONTROL', 'INSIGHT', 'ADMINISTRATION'];


function ConfigurationNotice() {
  return (
    <main className="min-h-screen bg-[#f7f7f5] flex items-center justify-center p-6">
      <section className="w-full max-w-lg rounded-3xl bg-white border border-stone-200 p-8 shadow-sm">
        <img src="/mael-foods-logo.svg" alt="MAEL FOODS" className="h-14 w-auto mb-8" />
        <p className="text-xs font-bold tracking-[.18em] text-orange-600">SYSTEM CONFIGURATION</p>
        <h1 className="mt-2 text-2xl font-semibold text-stone-900">Connect the MAEL FOODS workspace</h1>
        <p className="mt-3 text-sm leading-6 text-stone-600">The application is not exposing any secret credentials. Configure the browser-safe Supabase project URL and publishable key in the deployment environment, then redeploy.</p>
        <div className="mt-5 rounded-xl bg-stone-50 p-4 font-mono text-xs leading-6 text-stone-700">
          VITE_SUPABASE_URL<br />VITE_SUPABASE_PUBLISHABLE_KEY
        </div>
      </section>
    </main>
  );
}

function Login({ onLogin, onGoogleLogin }: { onLogin: (email: string, password: string) => Promise<void>; onGoogleLogin: () => Promise<void> }) {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [busy, setBusy] = useState(false);
  const [googleBusy, setGoogleBusy] = useState(false);
  const [error, setError] = useState('');

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError('');
    try {
      await onLogin(email.trim(), password);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Sign-in failed. Please try again.');
    } finally {
      setBusy(false);
    }
  }

  async function continueWithGoogle() {
    setGoogleBusy(true);
    setError('');
    try {
      await onGoogleLogin();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Google sign-in could not be started. Please try again.');
      setGoogleBusy(false);
    }
  }

  return (
    <main className="min-h-screen bg-[#f7f7f5] grid lg:grid-cols-2">
      <section className="hidden lg:flex flex-col justify-between bg-[#183f30] p-12 text-white">
        <img src="/mael-foods-logo.svg" alt="MAEL FOODS" className="h-16 w-fit rounded-lg" />
        <div className="max-w-xl">
          <p className="text-xs font-bold tracking-[.22em] text-orange-300">ENTERPRISE MANAGEMENT SYSTEM</p>
          <h1 className="mt-5 text-5xl font-semibold leading-tight">One operating system for the entire trade.</h1>
          <p className="mt-6 max-w-md text-base leading-7 text-emerald-100/80">Coordinate customers, suppliers, inventory, fulfilment and financial control in one accountable workspace.</p>
        </div>
        <p className="text-xs text-emerald-100/60">MAEL FOODS · Internal workspace</p>
      </section>
      <section className="flex items-center justify-center p-6 sm:p-10">
        <div className="w-full max-w-md">
          <img src="/mael-foods-logo.svg" alt="MAEL FOODS" className="h-12 w-fit rounded-md lg:hidden mb-10" />
          <p className="text-xs font-bold tracking-[.18em] text-orange-600">SECURE STAFF ACCESS</p>
          <h2 className="mt-3 text-3xl font-semibold tracking-tight text-stone-900">Welcome back</h2>
          <p className="mt-2 text-sm text-stone-500">Sign in using your authorised MAEL FOODS account.</p>
          <form onSubmit={submit} className="mt-8 space-y-5">
            <label className="block text-sm font-medium text-stone-700">Work email
              <input type="email" autoComplete="username" required value={email} onChange={e => setEmail(e.target.value)} className="mt-2 w-full rounded-xl border border-stone-300 bg-white px-4 py-3 outline-none focus:border-orange-500 focus:ring-2 focus:ring-orange-100" placeholder="name@maelfoods.com" />
            </label>
            <label className="block text-sm font-medium text-stone-700">Password
              <span className="relative mt-2 block">
                <input type={showPassword ? 'text' : 'password'} autoComplete="current-password" required value={password} onChange={e => setPassword(e.target.value)} className="w-full rounded-xl border border-stone-300 bg-white py-3 pl-4 pr-12 outline-none focus:border-orange-500 focus:ring-2 focus:ring-orange-100" placeholder="Enter your password" />
                <button type="button" onClick={() => setShowPassword(visible => !visible)} aria-label={showPassword ? 'Hide password' : 'Show password'} aria-pressed={showPassword} className="absolute inset-y-0 right-0 flex items-center px-4 text-stone-500 hover:text-orange-600 focus:outline-none focus-visible:ring-2 focus-visible:ring-orange-500 rounded-r-xl">
                  {showPassword ? <EyeOff size={18} /> : <Eye size={18} />}
                </button>
              </span>
            </label>
            {error && <p role="alert" className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</p>}
            <button disabled={busy} className="w-full rounded-xl bg-orange-600 px-4 py-3.5 text-sm font-semibold text-white transition hover:bg-orange-700 disabled:opacity-60">{busy ? 'Signing in…' : 'Sign in securely'}</button>
          </form>
          <div className="my-5 flex items-center gap-3 text-xs text-stone-400"><span className="h-px flex-1 bg-stone-200" /><span>OR</span><span className="h-px flex-1 bg-stone-200" /></div>
          <button type="button" disabled={busy || googleBusy} onClick={continueWithGoogle} className="flex w-full items-center justify-center gap-3 rounded-xl border border-stone-300 bg-white px-4 py-3.5 text-sm font-semibold text-stone-700 transition hover:bg-stone-50 disabled:opacity-60">
            <span aria-hidden="true" className="grid h-5 w-5 place-items-center rounded-full border border-stone-200 text-sm font-bold text-blue-600">G</span>
            {googleBusy ? 'Connecting to Google…' : 'Continue with Google'}
          </button>
          <p className="mt-6 text-xs leading-5 text-stone-400">Access is provisioned by an authorised system administrator. Public self-registration is disabled in this workspace. Google sign-in does not grant a role or workspace permissions.</p>
        </div>
      </section>
    </main>
  );
}

export default function App() {
  const [passwordSetupRequired, setPasswordSetupRequired] = useState(() => {
    const hash = new URLSearchParams(window.location.hash.replace(/^#/, ''));
    const query = new URLSearchParams(window.location.search);
    return ['invite', 'recovery'].includes(hash.get('type') || '') || ['invite', 'recovery'].includes(query.get('type') || '');
  });
  const [session, setSession] = useState<Session | null>(null);
  const [ready, setReady] = useState(false);
  const [permissions, setPermissions] = useState<string[] | null>(null);
  const [permissionError, setPermissionError] = useState('');
  const [active, setActive] = useState('dashboard');
  const [mobileOpen, setMobileOpen] = useState(false);
  const [profileOpen, setProfileOpen] = useState(false);

  const [supabase] = useState(() => {
    try { return getSupabaseClient(); }
    catch { return null; }
  });

  useEffect(() => {
    if (!supabase) { setReady(true); return; }

    // INITIAL_SESSION is emitted by Supabase after it has restored the
    // persisted session. Using one event stream avoids a getSession() race
    // that could overwrite a newer SIGNED_IN or SIGNED_OUT event.
    const { data: listener } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      setSession(nextSession);
      setReady(true);
    });

    return () => listener.subscription.unsubscribe();
  }, [supabase]);


  useEffect(() => {
    if (!supabase || !session) {
      setPermissions(null);
      setPermissionError('');
      return;
    }
    let active = true;
    setPermissions(null);
    setPermissionError('');
    supabase.rpc('current_user_permissions', { p_organisation_id: null }).then(({ data, error }) => {
      if (!active) return;
      if (error) {
        setPermissionError('Your role permissions could not be verified. Access is blocked until this is resolved.');
        setPermissions([]);
        return;
      }
      setPermissions((data ?? []).map((item: { permission_code: string }) => item.permission_code));
    });
    return () => { active = false; };
  }, [supabase, session?.user.id]);

  useEffect(() => {
    if (!canAccessModule(active, permissions)) setActive('dashboard');
  }, [active, permissions]);

  async function login(email: string, password: string) {
    if (!supabase) throw new Error('Supabase is not configured.');
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) throw error;
  }

  async function loginWithGoogle() {
    if (!supabase) throw new Error('Supabase is not configured.');
    const { error } = await supabase.auth.signInWithOAuth({
      provider: 'google',
      // Return to the origin that initiated sign-in. In production this is
      // https://ems.maelfoods.com, never the public marketing website.
      options: { redirectTo: window.location.origin },
    });
    if (error) throw error;
  }

  async function logout() {
    if (!supabase) return;
    const { error } = await supabase.auth.signOut();
    if (error) console.error('Sign out failed', error.message);
  }

  if (!supabase) return <ConfigurationNotice />;
  if (!ready) return <main className="min-h-screen grid place-items-center bg-[#f7f7f5] text-sm text-stone-500">Loading secure workspace…</main>;

  if (!session) return <Login onLogin={login} onGoogleLogin={loginWithGoogle} />;
  if (passwordSetupRequired) return <SetPassword supabase={supabase} onComplete={() => {
    window.history.replaceState({}, document.title, window.location.pathname);
    setPasswordSetupRequired(false);
  }} />;
  if (permissions === null) return <main className="min-h-screen grid place-items-center bg-[#f7f7f5] text-sm text-stone-500">Checking your assigned permissions…</main>;
  if (permissionError || permissions.length === 0) return (
    <main className="min-h-screen grid place-items-center bg-[#f7f7f5] p-6">
      <section className="w-full max-w-lg rounded-3xl border border-stone-200 bg-white p-8 shadow-sm">
        <img src="/mael-foods-logo.svg" alt="MAEL FOODS" className="mb-7 h-12 w-auto" />
        <p className="text-xs font-bold tracking-[.16em] text-orange-600">ACCESS CONTROL</p>
        <h1 className="mt-2 text-2xl font-semibold">Workspace access is not assigned</h1>
        <p className="mt-3 text-sm leading-6 text-stone-500">{permissionError || 'Your account is authenticated, but it has no active MAEL FOODS role assignment. An authorised administrator must provision your role before you can access business modules.'}</p>
        <button onClick={logout} className="mt-6 rounded-xl bg-[#183f30] px-5 py-3 text-sm font-semibold text-white">Sign out</button>
      </section>
    </main>
  );

  const activeModuleId = canAccessModule(active, permissions) ? active : 'dashboard';
  const selected = MODULES.find(item => item.id === activeModuleId) ?? MODULES[0];
  const displayName = session.user.email?.split('@')[0]?.replace(/[._-]/g, ' ') ?? 'Team member';

  return (
    <div className="min-h-screen bg-[#f7f7f5] text-stone-900">
      {mobileOpen && <button aria-label="Close navigation" onClick={() => setMobileOpen(false)} className="fixed inset-0 z-30 bg-black/30 lg:hidden" />}
      <aside className={`fixed inset-y-0 left-0 z-40 flex w-72 flex-col border-r border-stone-200 bg-white transition-transform lg:translate-x-0 ${mobileOpen ? 'translate-x-0' : '-translate-x-full'}`}>
        <div className="flex h-20 items-center border-b border-stone-100 px-6">
          <img src="/mael-foods-logo.svg" alt="MAEL FOODS" className="h-12 w-auto rounded-md" />
          <button onClick={() => setMobileOpen(false)} className="ml-auto rounded-lg p-2 text-stone-400 lg:hidden" aria-label="Close menu"><X size={18} /></button>
        </div>
        <div className="px-5 py-5">
          <div className="rounded-2xl bg-[#f7f7f5] p-3">
            <div className="flex items-center gap-2 text-xs font-semibold text-stone-700"><Building2 size={15} className="text-orange-600" /> MAEL FOODS</div>
            <p className="mt-1 pl-6 text-[11px] text-stone-400">Enterprise workspace</p>
          </div>
        </div>
        <nav className="flex-1 overflow-y-auto px-3 pb-4">
          {groups.filter(group => MODULES.some(item => item.group === group && canAccessModule(item.id, permissions))).map(group => (
            <div key={group} className="mb-5">
              <p className="px-3 pb-2 text-[10px] font-bold tracking-[.16em] text-stone-400">{group}</p>
              {MODULES.filter(item => item.group === group && canAccessModule(item.id, permissions)).map(item => {
                const Icon = item.icon;
                return <button key={item.id} onClick={() => { setActive(item.id); setMobileOpen(false); }} className={`mb-1 flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left text-sm transition ${active === item.id ? 'bg-orange-50 font-semibold text-orange-700' : 'text-stone-600 hover:bg-stone-50'}`}>
                  <Icon size={17} /><span className="flex-1">{item.label}</span>{item.state === 'building' && <span className="h-1.5 w-1.5 rounded-full bg-stone-300" />}
                </button>;
              })}
            </div>
          ))}
        </nav>
        <div className="border-t border-stone-100 p-4">
          <button onClick={() => setProfileOpen(v => !v)} className="flex w-full items-center gap-3 rounded-xl p-2 text-left hover:bg-stone-50">
            <div className="grid h-9 w-9 place-items-center rounded-full bg-[#183f30] text-xs font-bold text-white">{displayName.slice(0, 2).toUpperCase()}</div>
            <div className="min-w-0 flex-1"><p className="truncate text-sm font-semibold capitalize">{displayName}</p><p className="truncate text-xs text-stone-400">{session.user.email}</p></div><ChevronDown size={16} className="text-stone-400" />
          </button>
          {profileOpen && <button onClick={logout} className="mt-2 flex w-full items-center gap-2 rounded-lg px-3 py-2 text-sm text-red-600 hover:bg-red-50"><LogOut size={15} /> Sign out</button>}
        </div>
      </aside>

      <div className="lg:pl-72">
        <header className="sticky top-0 z-20 flex h-20 items-center justify-between border-b border-stone-200 bg-white/90 px-5 backdrop-blur sm:px-8">
          <div className="flex items-center gap-3">
            <button onClick={() => setMobileOpen(true)} className="rounded-lg p-2 text-stone-500 lg:hidden" aria-label="Open menu"><Menu size={20} /></button>
            <div><p className="text-xs text-stone-400">MAEL FOODS / WORKSPACE</p><h1 className="mt-0.5 text-lg font-semibold">{selected.label}</h1></div>
          </div>
          <div className="flex items-center gap-3"><span className="hidden rounded-full bg-emerald-50 px-3 py-1.5 text-xs font-medium text-emerald-700 sm:inline-flex"><Activity size={13} className="mr-1.5" /> Secure session</span><button onClick={logout} className="rounded-xl border border-stone-200 p-2.5 text-stone-500 hover:bg-stone-50" title="Sign out"><LogOut size={17} /></button></div>
        </header>

        <main className="mx-auto max-w-7xl p-5 sm:p-8">
          <Suspense fallback={<section className="rounded-2xl border border-stone-200 bg-white p-8 text-sm text-stone-500">Loading module…</section>}>
            {activeModuleId === 'dashboard' ? <>
            <div className="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
              <div><p className="text-sm text-stone-500">{new Intl.DateTimeFormat('en-TZ', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }).format(new Date())}</p><h2 className="mt-1 text-3xl font-semibold tracking-tight">Company overview</h2><p className="mt-2 text-sm text-stone-500">Your controlled operating workspace is connected.</p></div>
              <div className="rounded-xl border border-stone-200 bg-white px-4 py-2.5 text-xs text-stone-500"><span className="mr-2 inline-block h-2 w-2 rounded-full bg-emerald-500" />Authenticated as {session.user.email}</div>
            </div>
            <section className="mt-8 grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
              {[
                { label: 'Sales & customers', detail: 'Orders, pricing and collections', icon: ShoppingCart },
                { label: 'Procurement', detail: 'Suppliers and purchasing controls', icon: ClipboardCheck },
                { label: 'Inventory', detail: 'Warehouse stock and reservations', icon: Package },
                { label: 'Finance', detail: 'Ledger, cash and reconciliation', icon: Wallet },
              ].map(card => { const Icon = card.icon; return <div key={card.label} className="rounded-2xl border border-stone-200 bg-white p-5"><div className="flex h-10 w-10 items-center justify-center rounded-xl bg-orange-50 text-orange-600"><Icon size={19} /></div><h3 className="mt-4 font-semibold">{card.label}</h3><p className="mt-1 text-xs leading-5 text-stone-500">{card.detail}</p><p className="mt-4 text-[11px] font-medium text-stone-400">{card.label === 'Procurement' ? 'Purchase-order draft workflow available' : 'Operational workflow integration in progress'}</p></div>; })}
            </section>
            <section className="mt-6 grid gap-6 xl:grid-cols-[1.5fr_1fr]">
              <div className="rounded-2xl border border-stone-200 bg-white p-6">
                <div className="flex items-center justify-between"><div><h3 className="font-semibold">Implementation status</h3><p className="mt-1 text-xs text-stone-500">Verified platform foundations</p></div><ShieldCheck className="text-emerald-600" size={21} /></div>
                <div className="mt-6 space-y-4">
                  {[
                    ['Supabase authentication client', 'Connected client configuration'],
                    ['PostgreSQL business domains', 'Database schemas and tables exist'],
                    ['Database access controls', 'Row-level security enabled on most business tables'],
                    ['Operational workflows', 'Require application integration and end-to-end tests'],
                  ].map(([label, detail], i) => <div key={label} className="flex items-start gap-3"><div className={`mt-0.5 grid h-6 w-6 shrink-0 place-items-center rounded-full ${i < 3 ? 'bg-emerald-50 text-emerald-700' : 'bg-amber-50 text-amber-700'}`}>{i < 3 ? <ShieldCheck size={14} /> : <Activity size={14} />}</div><div><p className="text-sm font-medium">{label}</p><p className="mt-1 text-xs text-stone-500">{detail}</p></div></div>)}
                </div>
              </div>
              <div className="rounded-2xl bg-[#183f30] p-6 text-white">
                <p className="text-xs font-bold tracking-[.16em] text-orange-300">OPERATING STANDARD</p>
                <h3 className="mt-3 text-2xl font-semibold">Control first. Scale with confidence.</h3>
                <p className="mt-3 text-sm leading-6 text-emerald-100/75">MAEL FOODS operates as a principal trader. Purchasing, inventory, fulfilment, invoicing and accounting must remain connected and auditable.</p>
                <div className="mt-6 flex items-center gap-2 text-xs text-emerald-100/80"><ShieldCheck size={15} /> Role-based permissions and maker-checker controls</div>
              </div>
            </section>
            <p className="mt-8 text-xs leading-5 text-stone-400">Live financial and inventory KPIs are intentionally not fabricated. They will appear after secure reporting views and verified operational transactions are connected.</p>
          </> : activeModuleId === 'organisations' ? <OrganisationsModule supabase={supabase} /> : activeModuleId === 'partnerships' ? <PartnershipsModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'catalogue' ? <ProductCatalogueModule supabase={supabase} permissions={permissions} userId={session.user.id} /> : activeModuleId === 'supplier-pricing' ? <SupplierProductPricingModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'procurement' ? <ProcurementModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'inventory' ? <InventoryModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'sales' ? <SalesModule supabase={supabase} permissions={permissions} userId={session.user.id} /> : activeModuleId === 'finance' ? <FinanceModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'logistics' ? <LogisticsModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'governance' ? <GovernanceModule supabase={supabase} permissions={permissions} userId={session.user.id} /> : activeModuleId === 'people' ? <PeopleModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'reports' ? <ReportsModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'documents' ? <DocumentsModule supabase={supabase} permissions={permissions} /> : activeModuleId === 'settings' ? <SettingsModule supabase={supabase} permissions={permissions} /> : <section className="rounded-2xl border border-stone-200 bg-white p-8 sm:p-10">
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-orange-50 text-orange-600"><selected.icon size={22} /></div>
            <p className="mt-6 text-xs font-bold tracking-[.16em] text-orange-600">{selected.group}</p>
            <h2 className="mt-2 text-3xl font-semibold">{selected.label}</h2>
            <p className="mt-3 max-w-2xl text-sm leading-6 text-stone-500">{selected.description}. This module is included in the system build plan; its production screens and workflows are not yet enabled.</p>
            <div className="mt-8 rounded-xl border border-dashed border-stone-300 bg-stone-50 p-5"><p className="text-sm font-semibold text-stone-700">Module foundation</p><p className="mt-1 text-xs leading-5 text-stone-500">The next implementation stage connects this workspace to the approved database operations, permission checks, validation rules and audit events. No sample transactions are presented as real company records.</p></div>
          </section>}

          </Suspense>
          <footer className="mt-10 flex flex-col justify-between gap-2 border-t border-stone-200 pt-5 text-[11px] text-stone-400 sm:flex-row"><span>MAEL FOODS Enterprise Management System</span><span>Internal use · Access subject to role permissions</span></footer>
        </main>
      </div>
    </div>
  );
}
