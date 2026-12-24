import type { FormEvent } from 'react';
import { useState } from 'react';
import type { SupabaseClient } from '@supabase/supabase-js';
import { Eye, EyeOff, KeyRound, ShieldCheck } from 'lucide-react';

type Props = {
  supabase: SupabaseClient;
  onComplete: () => void;
};

export default function SetPassword({ supabase, onComplete }: Props) {
  const [password, setPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [showConfirmPassword, setShowConfirmPassword] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError('');
    setNotice('');
    if (password.length < 12) {
      setError('Use at least 12 characters for your new password.');
      return;
    }
    if (password !== confirmPassword) {
      setError('The passwords do not match.');
      return;
    }
    setBusy(true);
    try {
      const { error: updateError } = await supabase.auth.updateUser({ password });
      if (updateError) throw updateError;
      setNotice('Your password has been created. Opening your secure workspace…');
      window.setTimeout(onComplete, 700);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Password could not be saved. Please try again.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="min-h-screen bg-[#f7f7f5] flex items-center justify-center p-6">
      <section className="w-full max-w-md rounded-3xl border border-stone-200 bg-white p-7 shadow-sm sm:p-9">
        <img src="/mael-foods-logo.svg" alt="MAEL FOODS" className="mb-8 h-12 w-auto" />
        <div className="grid h-12 w-12 place-items-center rounded-2xl bg-orange-50 text-orange-700"><KeyRound size={22} /></div>
        <p className="mt-6 text-xs font-bold tracking-[.18em] text-orange-600">EMPLOYEE ACCOUNT ACTIVATION</p>
        <h1 className="mt-2 text-2xl font-semibold text-stone-900">Create your password</h1>
        <p className="mt-2 text-sm leading-6 text-stone-500">Your invitation has been verified. Create a private password to finish activating your MAEL FOODS staff account.</p>
        <form onSubmit={submit} className="mt-7 space-y-4">
          <label className="block text-sm font-medium text-stone-700">New password
            <span className="relative mt-2 block">
              <input type={showPassword ? 'text' : 'password'} autoComplete="new-password" required minLength={12} value={password} onChange={e => setPassword(e.target.value)} className="w-full rounded-xl border border-stone-300 px-4 py-3 pr-12 outline-none focus:border-orange-500 focus:ring-2 focus:ring-orange-100" placeholder="At least 12 characters" />
              <button type="button" onClick={() => setShowPassword(value => !value)} aria-label={showPassword ? 'Hide password' : 'Show password'} aria-pressed={showPassword} className="absolute inset-y-0 right-0 grid w-12 place-items-center rounded-r-xl text-stone-500 hover:text-orange-700 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-orange-500">
                {showPassword ? <EyeOff size={19} /> : <Eye size={19} />}
              </button>
            </span>
          </label>
          <label className="block text-sm font-medium text-stone-700">Confirm new password
            <span className="relative mt-2 block">
              <input type={showConfirmPassword ? 'text' : 'password'} autoComplete="new-password" required minLength={12} value={confirmPassword} onChange={e => setConfirmPassword(e.target.value)} className="w-full rounded-xl border border-stone-300 px-4 py-3 pr-12 outline-none focus:border-orange-500 focus:ring-2 focus:ring-orange-100" placeholder="Enter the same password again" />
              <button type="button" onClick={() => setShowConfirmPassword(value => !value)} aria-label={showConfirmPassword ? 'Hide password' : 'Show password'} aria-pressed={showConfirmPassword} className="absolute inset-y-0 right-0 grid w-12 place-items-center rounded-r-xl text-stone-500 hover:text-orange-700 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-orange-500">
                {showConfirmPassword ? <EyeOff size={19} /> : <Eye size={19} />}
              </button>
            </span>
          </label>
          {error && <p role="alert" className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</p>}
          {notice && <p role="status" className="rounded-xl bg-emerald-50 px-4 py-3 text-sm text-emerald-800">{notice}</p>}
          <button disabled={busy || !!notice} className="w-full rounded-xl bg-orange-600 px-4 py-3.5 text-sm font-semibold text-white hover:bg-orange-700 disabled:opacity-60">{busy ? 'Saving password…' : 'Create password & continue'}</button>
        </form>
        <p className="mt-6 flex items-start gap-2 text-xs leading-5 text-stone-400"><ShieldCheck size={15} className="mt-0.5 shrink-0" />Your account access is controlled by MAEL FOODS role assignments. Creating a password does not grant additional permissions.</p>
      </section>
    </main>
  );
}
