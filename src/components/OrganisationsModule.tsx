import { useCallback, useEffect, useMemo, useState } from 'react';
import type { FormEvent } from 'react';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  Building2, CheckCircle2, Clock3, Mail, Phone, Plus, RefreshCw,
  Search, ShieldCheck, Users, X
} from 'lucide-react';

type OrganisationRole = {
  role_code: 'CUSTOMER' | 'SUPPLIER';
  role_status: string;
};

type Organisation = {
  organisation_id: string;
  organisation_code: string;
  legal_name: string;
  trading_name: string | null;
  organisation_type: string;
  legal_form: string | null;
  registration_number: string | null;
  tax_identification_number: string | null;
  website_url: string | null;
  organisation_status: string;
  created_at: string;
  roles: OrganisationRole[];
  primary_contact: {
    contact_name: string;
    email_address: string | null;
    phone_number: string | null;
  } | null;
  contact_count: number;
};

type Props = { supabase: SupabaseClient };

const TYPE_OPTIONS = [
  ['COMPANY', 'Company'],
  ['SOLE_PROPRIETORSHIP', 'Sole proprietorship'],
  ['PARTNERSHIP', 'Partnership'],
  ['COOPERATIVE', 'Cooperative'],
  ['PUBLIC_INSTITUTION', 'Public institution'],
  ['NON_PROFIT', 'Non-profit organisation'],
  ['INDIVIDUAL_BUSINESS', 'Individual business'],
  ['OTHER', 'Other'],
] as const;

const initialForm = {
  legalName: '',
  tradingName: '',
  organisationType: 'COMPANY',
  legalForm: '',
  registrationNumber: '',
  taxNumber: '',
  website: '',
  roles: ['CUSTOMER'] as string[],
  contactName: '',
  contactEmail: '',
  contactPhone: '',
};

function statusClass(status: string) {
  if (status === 'ACTIVE' || status === 'VERIFIED') return 'bg-emerald-50 text-emerald-700';
  if (status === 'REJECTED' || status === 'SUSPENDED' || status === 'CLOSED') return 'bg-red-50 text-red-700';
  return 'bg-amber-50 text-amber-700';
}

function titleCase(value: string) {
  return value.toLowerCase().replaceAll('_', ' ').replace(/\b\w/g, character => character.toUpperCase());
}

export default function OrganisationsModule({ supabase }: Props) {
  const [organisations, setOrganisations] = useState<Organisation[]>([]);
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [query, setQuery] = useState('');
  const [roleFilter, setRoleFilter] = useState('ALL');
  const [showCreate, setShowCreate] = useState(false);
  const [saving, setSaving] = useState(false);
  const [formError, setFormError] = useState('');
  const [form, setForm] = useState(initialForm);
  const [selectedDetail, setSelectedDetail] = useState<any>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailError, setDetailError] = useState('');
  const [contactForm, setContactForm] = useState({ name: '', title: '', department: '', email: '', phone: '', type: 'GENERAL', primary: false, authorised: false });
  const [contactSaving, setContactSaving] = useState(false);
  const [countries, setCountries] = useState<Array<{country_id:string;country_name:string;country_code_alpha2:string}>>([]);
  const [addressForm, setAddressForm] = useState({ type: 'HEAD_OFFICE', countryId: '', street: '', building: '', ward: '', postal: '', poBox: '', primary: false, label: '' });
  const [addressSaving, setAddressSaving] = useState(false);
  const [verificationType, setVerificationType] = useState('BUSINESS_REGISTRATION');
  const [verificationReference, setVerificationReference] = useState('');
  const [verificationFile, setVerificationFile] = useState<File | null>(null);
  const [verificationSaving, setVerificationSaving] = useState(false);
  const [decisionReason, setDecisionReason] = useState('');
  const [reviewingId, setReviewingId] = useState('');

  const loadOrganisations = useCallback(async (quiet = false) => {
    if (quiet) setRefreshing(true);
    else setLoading(true);
    setError('');
    const { data, error: requestError } = await supabase.rpc('list_organisations');
    if (requestError) {
      setError(requestError.message || 'Unable to load organisation records.');
    } else {
      setOrganisations((Array.isArray(data) ? data : []) as Organisation[]);
    }
    setLoading(false);
    setRefreshing(false);
  }, [supabase]);

  useEffect(() => {
    void loadOrganisations();
  }, [loadOrganisations]);

  const filtered = useMemo(() => {
    const normalised = query.trim().toLowerCase();
    return organisations.filter(item => {
      const matchesQuery = !normalised || [
        item.legal_name,
        item.trading_name ?? '',
        item.organisation_code,
        item.registration_number ?? '',
        item.primary_contact?.contact_name ?? '',
      ].some(value => value.toLowerCase().includes(normalised));
      const matchesRole = roleFilter === 'ALL' || item.roles.some(role => role.role_code === roleFilter);
      return matchesQuery && matchesRole;
    });
  }, [organisations, query, roleFilter]);

  const counts = useMemo(() => ({
    total: organisations.length,
    suppliers: organisations.filter(item => item.roles.some(role => role.role_code === 'SUPPLIER')).length,
    customers: organisations.filter(item => item.roles.some(role => role.role_code === 'CUSTOMER')).length,
    pending: organisations.filter(item => item.organisation_status === 'PENDING' || item.organisation_status === 'UNDER_REVIEW').length,
  }), [organisations]);

  async function openDetails(item: Organisation) {
    setDetailLoading(true);
    setDetailError('');
    setSelectedDetail({ organisation: item, roles: [], contacts: [], addresses: [], verifications: [], agreements: [] });
    const [{ data, error: requestError }, { data: countryData }] = await Promise.all([
      supabase.rpc('get_organisation_detail', { p_organisation_id: item.organisation_id }),
      supabase.rpc('list_active_countries'),
    ]);
    setCountries(Array.isArray(countryData) ? countryData : []);
    if (requestError) setDetailError(requestError.message || 'Unable to load organisation details.');
    else setSelectedDetail(data);
    setDetailLoading(false);
  }

  async function addContact(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedDetail?.organisation?.organisation_id) return;
    setContactSaving(true);
    setDetailError('');
    const { error: requestError } = await supabase.rpc('add_organisation_contact', {
      p_organisation_id: selectedDetail.organisation.organisation_id,
      p_contact_name: contactForm.name.trim(),
      p_job_title: contactForm.title.trim() || null,
      p_department_name: contactForm.department.trim() || null,
      p_email_address: contactForm.email.trim() || null,
      p_phone_number: contactForm.phone.trim() || null,
      p_contact_type: contactForm.type,
      p_is_primary: contactForm.primary,
      p_is_authorised_contact: contactForm.authorised,
    });
    if (requestError) setDetailError(requestError.message || 'Contact could not be saved.');
    else {
      setContactForm({ name: '', title: '', department: '', email: '', phone: '', type: 'GENERAL', primary: false, authorised: false });
      await openDetails(selectedDetail.organisation);
      await loadOrganisations(true);
    }
    setContactSaving(false);
  }

  async function addAddress(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedDetail?.organisation?.organisation_id || !addressForm.countryId) return;
    setAddressSaving(true);
    setDetailError('');
    const { error: requestError } = await supabase.rpc('add_organisation_address', {
      p_organisation_id: selectedDetail.organisation.organisation_id,
      p_address_type: addressForm.type,
      p_country_id: addressForm.countryId,
      p_street_address: addressForm.street.trim() || null,
      p_building_name: addressForm.building.trim() || null,
      p_ward: addressForm.ward.trim() || null,
      p_postal_code: addressForm.postal.trim() || null,
      p_po_box: addressForm.poBox.trim() || null,
      p_is_primary: addressForm.primary,
      p_address_label: addressForm.label.trim() || null,
    });
    if (requestError) setDetailError(requestError.message || 'Address could not be saved.');
    else {
      setAddressForm({ type: 'HEAD_OFFICE', countryId: '', street: '', building: '', ward: '', postal: '', poBox: '', primary: false, label: '' });
      await openDetails(selectedDetail.organisation);
    }
    setAddressSaving(false);
  }

  async function submitVerification(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!selectedDetail?.organisation?.organisation_id || !verificationFile) return;
    const orgId = selectedDetail.organisation.organisation_id;
    const file = verificationFile;
    if (!['application/pdf','image/jpeg','image/png'].includes(file.type) || file.size > 10 * 1024 * 1024) {
      setDetailError('Choose a PDF, JPEG or PNG document no larger than 10 MB.');
      return;
    }
    setVerificationSaving(true);
    setDetailError('');
    const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, '_');
    const path = `${orgId}/${crypto.randomUUID()}-${safeName}`;
    const { error: uploadError } = await supabase.storage.from('organisation-verification-documents').upload(path, file, { contentType: file.type, upsert: false });
    if (uploadError) {
      setDetailError(uploadError.message || 'Document upload failed.');
      setVerificationSaving(false);
      return;
    }
    const { error: requestError } = await supabase.rpc('submit_organisation_verification', {
      p_organisation_id: orgId,
      p_verification_type: verificationType,
      p_verification_reference: verificationReference.trim() || null,
      p_document_path: path,
      p_document_name: file.name,
      p_document_mime_type: file.type,
      p_document_size_bytes: file.size,
    });
    if (requestError) {
      setDetailError(requestError.message || 'Verification record could not be created. The uploaded file remains private.');
    } else {
      setVerificationFile(null);
      setVerificationReference('');
      await openDetails(selectedDetail.organisation);
    }
    setVerificationSaving(false);
  }

  async function openVerificationDocument(path: string) {
    const tab = window.open('about:blank', '_blank');
    const { data, error: requestError } = await supabase.storage.from('organisation-verification-documents').createSignedUrl(path, 60);
    if (requestError || !data?.signedUrl) { tab?.close(); setDetailError(requestError?.message || 'Could not create a secure document link.'); return; }
    if (tab) tab.location.href = data.signedUrl;
    else window.location.assign(data.signedUrl);
  }

  async function reviewVerification(id: string, decision: 'VERIFIED' | 'REJECTED') {
    const reason = decisionReason.trim();
    if (!reason) { setDetailError('Enter reviewer notes before making a verification decision.'); return; }
    setReviewingId(id);
    setDetailError('');
    const { error: requestError } = await supabase.rpc('review_organisation_verification', {
      p_verification_id: id, p_decision: decision, p_reviewer_notes: reason,
    });
    if (requestError) setDetailError(requestError.message || 'Verification review failed.');
    else { setDecisionReason(''); await openDetails(selectedDetail.organisation); }
    setReviewingId('');
  }

  async function reviewRole(id: string, decision: 'APPROVED' | 'REJECTED') {
    const reason = decisionReason.trim();
    if (!reason) { setDetailError('Enter a reason before approving or rejecting a role.'); return; }
    setReviewingId(id);
    setDetailError('');
    const { error: requestError } = await supabase.rpc('review_organisation_role', {
      p_organisation_role_id: id, p_decision: decision, p_reason: reason,
    });
    if (requestError) setDetailError(requestError.message || 'Role review failed.');
    else { setDecisionReason(''); await openDetails(selectedDetail.organisation); await loadOrganisations(true); }
    setReviewingId('');
  }

  function toggleRole(role: string) {
    setForm(current => ({
      ...current,
      roles: current.roles.includes(role)
        ? current.roles.filter(item => item !== role)
        : [...current.roles, role],
    }));
  }

  async function submitOrganisation(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if ((form.contactEmail.trim() || form.contactPhone.trim()) && !form.contactName.trim()) {
      setFormError('Enter the contact name before adding an email address or phone number.');
      return;
    }
    setSaving(true);
    setFormError('');
    setNotice('');
    const { data, error: requestError } = await supabase.rpc('create_organisation_with_roles', {
      p_legal_name: form.legalName.trim(),
      p_trading_name: form.tradingName.trim() || null,
      p_organisation_type: form.organisationType,
      p_legal_form: form.legalForm.trim() || null,
      p_registration_number: form.registrationNumber.trim() || null,
      p_tax_identification_number: form.taxNumber.trim() || null,
      p_website_url: form.website.trim() || null,
      p_roles: form.roles,
      p_contact_name: form.contactName.trim() || null,
      p_contact_email: form.contactEmail.trim() || null,
      p_contact_phone: form.contactPhone.trim() || null,
    });

    if (requestError) {
      setFormError(requestError.message || 'The organisation could not be created.');
      setSaving(false);
      return;
    }

    const result = data as { organisation_code?: string } | null;
    setShowCreate(false);
    setForm(initialForm);
    setNotice(`Organisation created as ${result?.organisation_code ?? 'a pending record'}. Role approval and verification remain outstanding.`);
    setSaving(false);
    await loadOrganisations(true);
  }

  return (
    <div className="space-y-7">
      <div className="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
        <div>
          <p className="text-xs font-bold tracking-[.16em] text-orange-600">MASTER DATA / COUNTERPARTIES</p>
          <h2 className="mt-2 text-3xl font-semibold tracking-tight">Organisations</h2>
          <p className="mt-2 max-w-2xl text-sm leading-6 text-stone-500">One organisation record can act as a supplier, a customer, or both. Roles and verification are controlled separately.</p>
        </div>
        <div className="flex gap-2">
          <button onClick={() => void loadOrganisations(true)} disabled={refreshing || loading} className="inline-flex items-center gap-2 rounded-xl border border-stone-200 bg-white px-4 py-3 text-sm font-medium text-stone-700 hover:bg-stone-50 disabled:opacity-50">
            <RefreshCw size={16} className={refreshing ? 'animate-spin' : ''} /> Refresh
          </button>
          <button onClick={() => { setShowCreate(true); setFormError(''); }} className="inline-flex items-center gap-2 rounded-xl bg-orange-600 px-4 py-3 text-sm font-semibold text-white hover:bg-orange-700">
            <Plus size={17} /> Add organisation
          </button>
        </div>
      </div>

      <section className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {[
          { label: 'Total organisations', value: counts.total, icon: Building2 },
          { label: 'Suppliers', value: counts.suppliers, icon: ShieldCheck },
          { label: 'Customers', value: counts.customers, icon: Users },
          { label: 'Pending review', value: counts.pending, icon: Clock3 },
        ].map(card => {
          const Icon = card.icon;
          return <div key={card.label} className="rounded-2xl border border-stone-200 bg-white p-5">
            <div className="flex items-center justify-between"><p className="text-xs font-medium text-stone-500">{card.label}</p><Icon size={17} className="text-orange-600" /></div>
            <p className="mt-3 text-3xl font-semibold tabular-nums">{card.value}</p>
          </div>;
        })}
      </section>

      {notice && <div role="status" className="flex items-start gap-2 rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-sm text-emerald-800"><CheckCircle2 size={17} className="mt-0.5 shrink-0" />{notice}<button onClick={() => setNotice('')} className="ml-auto" aria-label="Dismiss notice"><X size={16} /></button></div>}
      {error && <div role="alert" className="rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}

      <section className="overflow-hidden rounded-2xl border border-stone-200 bg-white">
        <div className="flex flex-col gap-3 border-b border-stone-100 p-4 sm:flex-row">
          <label className="relative flex-1">
            <Search size={16} className="absolute left-3 top-1/2 -translate-y-1/2 text-stone-400" />
            <input value={query} onChange={event => setQuery(event.target.value)} placeholder="Search name, code, registration or contact" className="w-full rounded-xl border border-stone-200 py-2.5 pl-9 pr-3 text-sm outline-none focus:border-orange-400" />
          </label>
          <select value={roleFilter} onChange={event => setRoleFilter(event.target.value)} className="rounded-xl border border-stone-200 bg-white px-3 py-2.5 text-sm outline-none focus:border-orange-400">
            <option value="ALL">All roles</option>
            <option value="SUPPLIER">Suppliers</option>
            <option value="CUSTOMER">Customers</option>
          </select>
        </div>

        {loading ? <div className="p-10 text-center text-sm text-stone-500">Loading organisation records…</div> :
          filtered.length === 0 ? <div className="p-10 text-center">
            <Building2 size={25} className="mx-auto text-stone-300" />
            <p className="mt-3 text-sm font-semibold text-stone-700">{organisations.length ? 'No matching organisations' : 'No organisations recorded yet'}</p>
            <p className="mt-1 text-xs text-stone-500">{organisations.length ? 'Try another search or role filter.' : 'Add your first supplier or customer to begin building the master register.'}</p>
          </div> :
          <div className="overflow-x-auto">
            <table className="w-full min-w-[760px] text-left">
              <thead className="bg-stone-50 text-[11px] font-semibold uppercase tracking-wide text-stone-500">
                <tr><th className="px-5 py-3">Organisation</th><th className="px-5 py-3">Business role</th><th className="px-5 py-3">Primary contact</th><th className="px-5 py-3">Status</th><th className="px-5 py-3">Created</th></tr>
              </thead>
              <tbody className="divide-y divide-stone-100">
                {filtered.map(item => <tr key={item.organisation_id} className="align-top hover:bg-stone-50/70">
                  <td className="px-5 py-4">
                    <p className="text-sm font-semibold text-stone-900">{item.trading_name || item.legal_name}</p>
                    {item.trading_name && <p className="mt-0.5 text-xs text-stone-500">{item.legal_name}</p>}
                    <p className="mt-1 font-mono text-[11px] text-stone-400">{item.organisation_code}</p><button onClick={() => void openDetails(item)} className="mt-2 text-xs font-semibold text-orange-700 hover:text-orange-800">View full record →</button>
                  </td>
                  <td className="px-5 py-4"><div className="flex flex-wrap gap-1.5">{item.roles.map(role => <span key={role.role_code} className="rounded-full bg-orange-50 px-2.5 py-1 text-[11px] font-medium text-orange-700">{titleCase(role.role_code)}</span>)}</div><p className="mt-1 text-[11px] text-stone-400">{titleCase(item.organisation_type)}</p></td>
                  <td className="px-5 py-4">
                    {item.primary_contact ? <div className="space-y-1"><p className="text-sm text-stone-700">{item.primary_contact.contact_name}</p>{item.primary_contact.email_address && <p className="flex items-center gap-1.5 text-xs text-stone-500"><Mail size={12} />{item.primary_contact.email_address}</p>}{item.primary_contact.phone_number && <p className="flex items-center gap-1.5 text-xs text-stone-500"><Phone size={12} />{item.primary_contact.phone_number}</p>}</div> : <span className="text-xs text-stone-400">No primary contact</span>}
                  </td>
                  <td className="px-5 py-4"><span className={`rounded-full px-2.5 py-1 text-[11px] font-semibold ${statusClass(item.organisation_status)}`}>{titleCase(item.organisation_status)}</span><p className="mt-1 text-[11px] text-stone-400">{item.contact_count} contact(s)</p></td>
                  <td className="px-5 py-4 text-xs text-stone-500">{new Intl.DateTimeFormat('en-TZ', { day: '2-digit', month: 'short', year: 'numeric' }).format(new Date(item.created_at))}</td>
                </tr>)}
              </tbody>
            </table>
          </div>}
        <div className="border-t border-stone-100 px-5 py-3 text-xs text-stone-400">Showing {filtered.length} of {organisations.length} organisation records. Records are stored in the MAEL FOODS PostgreSQL database.</div>
      </section>

      {showCreate && <div className="fixed inset-0 z-50 flex items-start justify-center overflow-y-auto bg-stone-950/40 p-4 sm:p-8">
        <section role="dialog" aria-modal="true" aria-labelledby="create-organisation-title" className="my-auto w-full max-w-3xl rounded-2xl bg-white shadow-2xl">
          <div className="flex items-start justify-between border-b border-stone-100 p-6">
            <div><p className="text-xs font-bold tracking-[.16em] text-orange-600">MASTER DATA</p><h3 id="create-organisation-title" className="mt-1 text-xl font-semibold">Add organisation</h3><p className="mt-1 text-xs text-stone-500">The record and selected roles will be created with pending status.</p></div>
            <button onClick={() => setShowCreate(false)} className="rounded-lg p-2 text-stone-400 hover:bg-stone-100" aria-label="Close"><X size={18} /></button>
          </div>
          <form onSubmit={submitOrganisation} className="space-y-6 p-6">
            <div className="grid gap-4 sm:grid-cols-2">
              <label className="text-sm font-medium text-stone-700 sm:col-span-2">Legal / registered name *
                <input required maxLength={200} value={form.legalName} onChange={event => setForm(current => ({ ...current, legalName: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" placeholder="Registered legal name" />
              </label>
              <label className="text-sm font-medium text-stone-700">Trading name
                <input maxLength={200} value={form.tradingName} onChange={event => setForm(current => ({ ...current, tradingName: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" placeholder="Public-facing business name" />
              </label>
              <label className="text-sm font-medium text-stone-700">Organisation type *
                <select required value={form.organisationType} onChange={event => setForm(current => ({ ...current, organisationType: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 bg-white px-3 py-2.5 font-normal outline-none focus:border-orange-400">
                  {TYPE_OPTIONS.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
                </select>
              </label>
              <label className="text-sm font-medium text-stone-700">Legal form
                <input value={form.legalForm} onChange={event => setForm(current => ({ ...current, legalForm: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" placeholder="e.g. Limited company" />
              </label>
              <label className="text-sm font-medium text-stone-700">Registration number
                <input value={form.registrationNumber} onChange={event => setForm(current => ({ ...current, registrationNumber: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" />
              </label>
              <label className="text-sm font-medium text-stone-700">Tax identification number
                <input value={form.taxNumber} onChange={event => setForm(current => ({ ...current, taxNumber: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" />
              </label>
              <label className="text-sm font-medium text-stone-700 sm:col-span-2">Website
                <input type="url" value={form.website} onChange={event => setForm(current => ({ ...current, website: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" placeholder="https://" />
              </label>
            </div>

            <div className="border-t border-stone-100 pt-5">
              <p className="text-sm font-semibold text-stone-800">Business relationship *</p>
              <p className="mt-1 text-xs text-stone-500">Choose one or both. A single organisation record can have both roles.</p>
              <div className="mt-3 flex flex-wrap gap-3">
                {['SUPPLIER', 'CUSTOMER'].map(role => <label key={role} className="flex cursor-pointer items-center gap-2 rounded-xl border border-stone-200 px-4 py-3 text-sm font-medium text-stone-700 hover:border-orange-300">
                  <input type="checkbox" checked={form.roles.includes(role)} onChange={() => toggleRole(role)} className="accent-orange-600" />{titleCase(role)}
                </label>)}
              </div>
            </div>

            <div className="border-t border-stone-100 pt-5">
              <p className="text-sm font-semibold text-stone-800">Primary contact <span className="font-normal text-stone-400">(optional)</span></p>
              <div className="mt-3 grid gap-4 sm:grid-cols-3">
                <label className="text-sm font-medium text-stone-700">Contact name
                  <input value={form.contactName} onChange={event => setForm(current => ({ ...current, contactName: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" />
                </label>
                <label className="text-sm font-medium text-stone-700">Email
                  <input type="email" value={form.contactEmail} onChange={event => setForm(current => ({ ...current, contactEmail: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" />
                </label>
                <label className="text-sm font-medium text-stone-700">Phone
                  <input type="tel" value={form.contactPhone} onChange={event => setForm(current => ({ ...current, contactPhone: event.target.value }))} className="mt-1.5 w-full rounded-xl border border-stone-200 px-3 py-2.5 font-normal outline-none focus:border-orange-400" placeholder="+255…" />
                </label>
              </div>
              <p className="mt-2 text-[11px] text-stone-400">A contact name is required before the optional contact details are saved.</p>
            </div>

            {formError && <div role="alert" className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{formError}</div>}
            <div className="flex flex-col-reverse justify-end gap-2 border-t border-stone-100 pt-5 sm:flex-row">
              <button type="button" onClick={() => setShowCreate(false)} className="rounded-xl border border-stone-200 px-5 py-3 text-sm font-medium text-stone-600 hover:bg-stone-50">Cancel</button>
              <button type="submit" disabled={saving || form.roles.length === 0} className="rounded-xl bg-orange-600 px-5 py-3 text-sm font-semibold text-white hover:bg-orange-700 disabled:cursor-not-allowed disabled:opacity-50">{saving ? 'Saving organisation…' : 'Create pending organisation'}</button>
            </div>
          </form>
        </section>
      </div>}

      {selectedDetail && <div className="fixed inset-0 z-[60] flex items-start justify-center overflow-y-auto bg-stone-950/40 p-4 sm:p-8">
        <section role="dialog" aria-modal="true" aria-labelledby="organisation-detail-title" className="my-auto w-full max-w-5xl rounded-2xl bg-white shadow-2xl">
          <div className="flex items-start justify-between border-b border-stone-100 p-6">
            <div><p className="text-xs font-bold tracking-[.16em] text-orange-600">ORGANISATION MASTER RECORD</p><h3 id="organisation-detail-title" className="mt-1 text-2xl font-semibold">{selectedDetail.organisation?.trading_name || selectedDetail.organisation?.legal_name}</h3><p className="mt-1 font-mono text-xs text-stone-400">{selectedDetail.organisation?.organisation_code}</p></div>
            <button onClick={() => { setSelectedDetail(null); setDetailError(''); }} className="rounded-lg p-2 text-stone-400 hover:bg-stone-100" aria-label="Close details"><X size={18} /></button>
          </div>
          <div className="space-y-6 p-6">
            {detailLoading && <p className="text-sm text-stone-500">Loading full organisation record…</p>}
            {detailError && <div role="alert" className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{detailError}</div>}
            {!detailLoading && selectedDetail.organisation && <>
              <div className="rounded-xl border border-orange-100 bg-orange-50/60 p-4"><label className="block text-xs font-semibold text-stone-700">Decision reason / reviewer notes (required before approving, rejecting or verifying)</label><textarea value={decisionReason} onChange={e => setDecisionReason(e.target.value)} rows={2} placeholder="Record the evidence checked and the reason for the decision…" className="mt-2 w-full rounded-lg border border-stone-200 bg-white px-3 py-2 text-sm" /></div>
              <div className="grid gap-3 sm:grid-cols-3">
                <div className="rounded-xl bg-stone-50 p-4"><p className="text-xs text-stone-500">Legal name</p><p className="mt-1 text-sm font-semibold">{selectedDetail.organisation.legal_name}</p></div>
                <div className="rounded-xl bg-stone-50 p-4"><p className="text-xs text-stone-500">Registration number</p><p className="mt-1 text-sm font-semibold">{selectedDetail.organisation.registration_number || 'Not recorded'}</p></div>
                <div className="rounded-xl bg-stone-50 p-4"><p className="text-xs text-stone-500">TIN</p><p className="mt-1 text-sm font-semibold">{selectedDetail.organisation.tax_identification_number || 'Not recorded'}</p></div>
              </div>
              <div className="grid gap-5 lg:grid-cols-2">
                <section className="rounded-xl border border-stone-200 p-4">
                  <div className="mb-3 flex items-center justify-between"><h4 className="font-semibold">Contacts ({selectedDetail.contacts?.length || 0})</h4></div>
                  <div className="space-y-3">
                    {(selectedDetail.contacts || []).map((contact: any) => <div key={contact.organisation_contact_id} className="rounded-lg bg-stone-50 p-3"><div className="flex flex-wrap items-center gap-2"><p className="text-sm font-semibold">{contact.contact_name}</p>{contact.is_primary && <span className="rounded-full bg-orange-50 px-2 py-0.5 text-[10px] font-semibold text-orange-700">Primary</span>}{contact.is_authorised_contact && <span className="rounded-full bg-emerald-50 px-2 py-0.5 text-[10px] font-semibold text-emerald-700">Authorised</span>}</div><p className="mt-1 text-xs text-stone-500">{contact.job_title || contact.contact_type} · {contact.email_address || 'No email'} · {contact.phone_number || 'No phone'}</p></div>)}
                    {(!selectedDetail.contacts || selectedDetail.contacts.length === 0) && <p className="text-xs text-stone-400">No contacts recorded.</p>}
                  </div>
                  <form onSubmit={addContact} className="mt-4 space-y-3 border-t border-stone-100 pt-4">
                    <p className="text-sm font-semibold">Add contact</p>
                    <div className="grid gap-2 sm:grid-cols-2">
                      <input required value={contactForm.name} onChange={e => setContactForm(v => ({...v,name:e.target.value}))} placeholder="Full name *" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input value={contactForm.title} onChange={e => setContactForm(v => ({...v,title:e.target.value}))} placeholder="Job title" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input type="email" value={contactForm.email} onChange={e => setContactForm(v => ({...v,email:e.target.value}))} placeholder="Email" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input value={contactForm.phone} onChange={e => setContactForm(v => ({...v,phone:e.target.value}))} placeholder="Phone" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <select value={contactForm.type} onChange={e => setContactForm(v => ({...v,type:e.target.value}))} className="rounded-lg border border-stone-200 bg-white px-3 py-2 text-sm"><option value="GENERAL">General</option><option value="SALES">Sales</option><option value="PROCUREMENT">Procurement</option><option value="FINANCE">Finance</option><option value="OPERATIONS">Operations</option><option value="MANAGEMENT">Management</option><option value="LEGAL">Legal</option><option value="OTHER">Other</option></select>
                      <label className="flex items-center gap-2 text-xs text-stone-600"><input type="checkbox" checked={contactForm.primary} onChange={e => setContactForm(v => ({...v,primary:e.target.checked}))} className="accent-orange-600" /> Set as primary contact</label>
                      <label className="flex items-center gap-2 text-xs text-stone-600"><input type="checkbox" checked={contactForm.authorised} onChange={e => setContactForm(v => ({...v,authorised:e.target.checked}))} className="accent-orange-600" /> Authorised representative</label>
                    </div>
                    <button disabled={contactSaving} className="rounded-lg bg-orange-600 px-4 py-2 text-xs font-semibold text-white disabled:opacity-50">{contactSaving ? 'Saving…' : 'Save contact'}</button>
                  </form>
                </section>
                <section className="rounded-xl border border-stone-200 p-4">
                  <h4 className="mb-3 font-semibold">Addresses ({selectedDetail.addresses?.length || 0})</h4>
                  <div className="space-y-3">{(selectedDetail.addresses || []).map((address: any) => <div key={address.organisation_address_id} className="rounded-lg bg-stone-50 p-3"><div className="flex items-center gap-2"><p className="text-sm font-semibold">{titleCase(address.address_type)}</p>{address.is_primary && <span className="rounded-full bg-orange-50 px-2 py-0.5 text-[10px] font-semibold text-orange-700">Primary</span>}</div><p className="mt-1 text-xs text-stone-500">{[address.building_name,address.street_address,address.ward,address.postal_code,address.po_box].filter(Boolean).join(', ') || 'Address details not recorded'} · {countries.find(country => country.country_id === address.country_id)?.country_name || address.country_id}</p></div>)}{(!selectedDetail.addresses || selectedDetail.addresses.length === 0) && <p className="text-xs text-stone-400">No addresses recorded.</p>}</div>
                  <form onSubmit={addAddress} className="mt-4 space-y-3 border-t border-stone-100 pt-4">
                    <p className="text-sm font-semibold">Add address</p>
                    <div className="grid gap-2 sm:grid-cols-2">
                      <select required value={addressForm.type} onChange={e => setAddressForm(v => ({...v,type:e.target.value}))} className="rounded-lg border border-stone-200 bg-white px-3 py-2 text-sm"><option value="REGISTERED">Registered</option><option value="HEAD_OFFICE">Head office</option><option value="BILLING">Billing</option><option value="DELIVERY">Delivery</option><option value="WAREHOUSE">Warehouse</option><option value="BRANCH">Branch</option><option value="OTHER">Other</option></select>
                      <select required value={addressForm.countryId} onChange={e => setAddressForm(v => ({...v,countryId:e.target.value}))} className="rounded-lg border border-stone-200 bg-white px-3 py-2 text-sm"><option value="">Select country *</option>{countries.map(country => <option key={country.country_id} value={country.country_id}>{country.country_name}</option>)}</select>
                      <input value={addressForm.label} onChange={e => setAddressForm(v => ({...v,label:e.target.value}))} placeholder="Address label" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input value={addressForm.building} onChange={e => setAddressForm(v => ({...v,building:e.target.value}))} placeholder="Building / premises" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input value={addressForm.street} onChange={e => setAddressForm(v => ({...v,street:e.target.value}))} placeholder="Street / road" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input value={addressForm.ward} onChange={e => setAddressForm(v => ({...v,ward:e.target.value}))} placeholder="Ward / locality" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input value={addressForm.postal} onChange={e => setAddressForm(v => ({...v,postal:e.target.value}))} placeholder="Postal code" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                      <input value={addressForm.poBox} onChange={e => setAddressForm(v => ({...v,poBox:e.target.value}))} placeholder="P.O. Box" className="rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                    </div>
                    <label className="flex items-center gap-2 text-xs text-stone-600"><input type="checkbox" checked={addressForm.primary} onChange={e => setAddressForm(v => ({...v,primary:e.target.checked}))} className="accent-orange-600" /> Set as primary address</label>
                    <button disabled={addressSaving || !countries.length} className="rounded-lg bg-orange-600 px-4 py-2 text-xs font-semibold text-white disabled:opacity-50">{addressSaving ? 'Saving…' : 'Save address'}</button>
                  </form>
                </section>
              </div>
              <div className="grid gap-5 lg:grid-cols-3">
                <section className="rounded-xl border border-stone-200 p-4"><h4 className="font-semibold">Business roles</h4>{(selectedDetail.roles || []).map((role: any) => <div key={role.organisation_role_id} className="mt-3 border-t border-stone-100 pt-3"><p className="text-sm font-semibold">{titleCase(role.role_code)} · <span className="font-normal text-stone-500">{titleCase(role.role_status)}</span></p>{role.role_status === 'PENDING' && <div className="mt-2 flex gap-2"><button disabled={reviewingId===role.organisation_role_id} onClick={() => void reviewRole(role.organisation_role_id,'APPROVED')} className="rounded-lg bg-emerald-600 px-3 py-1.5 text-xs font-semibold text-white disabled:opacity-50">Approve</button><button disabled={reviewingId===role.organisation_role_id} onClick={() => void reviewRole(role.organisation_role_id,'REJECTED')} className="rounded-lg bg-red-50 px-3 py-1.5 text-xs font-semibold text-red-700 disabled:opacity-50">Reject</button></div>}</div>)}</section>
                <section className="rounded-xl border border-stone-200 p-4"><h4 className="font-semibold">Verification records ({selectedDetail.verifications?.length || 0})</h4><div className="mt-3 space-y-3">{(selectedDetail.verifications || []).map((item: any) => <div key={item.organisation_verification_id} className="rounded-lg bg-stone-50 p-3"><p className="text-sm font-semibold">{titleCase(item.verification_type)} · <span className="font-normal text-stone-500">{titleCase(item.verification_status)}</span></p><p className="mt-1 text-xs text-stone-500">{item.document_name || 'Document metadata unavailable'}{item.verification_reference ? ` · Ref: ${item.verification_reference}` : ''}</p>{item.document_path && <button onClick={() => void openVerificationDocument(item.document_path)} className="mt-2 text-xs font-semibold text-orange-700 hover:text-orange-800">Open private document ↗</button>}{item.reviewer_notes && <p className="mt-1 text-xs text-stone-500">Review: {item.reviewer_notes}</p>}{['PENDING','IN_REVIEW'].includes(item.verification_status) && <div className="mt-2 flex gap-2"><button disabled={reviewingId===item.organisation_verification_id} onClick={() => void reviewVerification(item.organisation_verification_id,'VERIFIED')} className="rounded-lg bg-emerald-600 px-3 py-1.5 text-xs font-semibold text-white disabled:opacity-50">Verify</button><button disabled={reviewingId===item.organisation_verification_id} onClick={() => void reviewVerification(item.organisation_verification_id,'REJECTED')} className="rounded-lg bg-red-50 px-3 py-1.5 text-xs font-semibold text-red-700 disabled:opacity-50">Reject</button></div>}</div>)}{(!selectedDetail.verifications || selectedDetail.verifications.length===0) && <p className="text-xs text-stone-400">No verification records submitted.</p>}</div>
                  <form onSubmit={submitVerification} className="mt-4 space-y-3 border-t border-stone-100 pt-4">
                    <p className="text-sm font-semibold">Submit verification document</p>
                    <select value={verificationType} onChange={e => setVerificationType(e.target.value)} className="w-full rounded-lg border border-stone-200 bg-white px-3 py-2 text-sm"><option value="BUSINESS_REGISTRATION">Business registration</option><option value="TAX_IDENTIFICATION">Tax identification</option><option value="BUSINESS_LICENCE">Business licence</option><option value="BANK_ACCOUNT">Bank account</option><option value="IDENTITY">Identity</option><option value="ADDRESS">Address</option><option value="FOOD_SAFETY">Food safety</option><option value="OTHER">Other</option></select>
                    <input value={verificationReference} onChange={e => setVerificationReference(e.target.value)} placeholder="Document reference (optional)" className="w-full rounded-lg border border-stone-200 px-3 py-2 text-sm" />
                    <input required type="file" accept=".pdf,.jpg,.jpeg,.png,application/pdf,image/jpeg,image/png" onChange={e => setVerificationFile(e.target.files?.[0] || null)} className="w-full text-xs text-stone-600" />
                    <p className="text-[11px] text-stone-400">Private storage. PDF/JPEG/PNG only, maximum 10 MB. Review decisions require a different authorised user.</p>
                    <button disabled={verificationSaving || !verificationFile} className="rounded-lg bg-orange-600 px-4 py-2 text-xs font-semibold text-white disabled:opacity-50">{verificationSaving ? 'Uploading…' : 'Upload and submit'}</button>
                  </form>
                </section>
                <section className="rounded-xl border border-stone-200 p-4"><h4 className="font-semibold">Agreements</h4><p className="mt-2 text-sm text-stone-600">{selectedDetail.agreements?.length || 0} record(s)</p>{(selectedDetail.agreements || []).map((item: any) => <p key={item.organisation_agreement_id} className="mt-1 text-xs text-stone-500">{item.agreement_title} · {titleCase(item.agreement_status)}</p>)}</section>
              </div>
            </>}
          </div>
        </section>
      </div>}
    </div>
  );
}
