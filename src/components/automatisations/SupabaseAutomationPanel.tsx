import React, { useCallback, useEffect, useState } from 'react';
import { Activity, LockKeyhole, LogIn, LogOut, Plus, RefreshCw, ShieldCheck } from 'lucide-react';
import {
  activateLiveAutomationRule,
  createLiveAutomationRule,
  hasStoredSupabaseSession,
  hasSupabaseBrowserConfig,
  LiveAutomationWorkspace,
  loadLiveAutomationWorkspace,
  pauseLiveAutomationRule,
  signInSupabase,
  signOutSupabase,
} from '../../services/supabaseAutomation';

const inputClass = 'w-full rounded-lg border border-slate-200 px-3 py-2.5 text-sm outline-none focus:border-teal-600 focus:ring-2 focus:ring-teal-100';

export const SupabaseAutomationPanel: React.FC = () => {
  const configured = hasSupabaseBrowserConfig();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [ruleName, setRuleName] = useState('Préparer une relance après qualification');
  const [workspace, setWorkspace] = useState<LiveAutomationWorkspace | null>(null);
  const [connected, setConnected] = useState(hasStoredSupabaseSession());
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const refresh = useCallback(async () => {
    setBusy(true);
    setError('');
    try {
      const data = await loadLiveAutomationWorkspace();
      setWorkspace(data);
      setConnected(true);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Impossible de charger les automatisations.');
      if (/Connectez-vous|session Supabase/i.test(cause instanceof Error ? cause.message : '')) setConnected(false);
    } finally {
      setBusy(false);
    }
  }, []);

  useEffect(() => {
    if (connected && configured) void refresh();
  }, [connected, configured, refresh]);

  const handleSignIn = async (event: React.FormEvent) => {
    event.preventDefault();
    setBusy(true);
    setError('');
    setNotice('');
    try {
      await signInSupabase(email, password);
      setPassword('');
      setConnected(true);
      await refresh();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Connexion impossible.');
    } finally {
      setBusy(false);
    }
  };

  const handleCreate = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!workspace) return;
    setBusy(true);
    setError('');
    setNotice('');
    try {
      await createLiveAutomationRule(workspace.orgId, ruleName);
      setRuleName('Préparer une relance après qualification');
      setNotice('Brouillon créé dans votre organisation Supabase. Il reste inactif.');
      await refresh();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Création impossible.');
    } finally {
      setBusy(false);
    }
  };

  const handleRuleAction = async (ruleId: string, action: 'activate' | 'pause') => {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      if (action === 'activate') await activateLiveAutomationRule(ruleId);
      else await pauseLiveAutomationRule(ruleId);
      setNotice(action === 'activate' ? 'Règle activée après validation serveur.' : 'Règle suspendue.');
      await refresh();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Action impossible.');
    } finally {
      setBusy(false);
    }
  };

  const handleSignOut = () => {
    signOutSupabase();
    setWorkspace(null);
    setConnected(false);
    setNotice('Session Supabase fermée.');
    setError('');
  };

  return (
    <section className="space-y-4 rounded-xl border border-slate-200 bg-white p-5">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <div className="flex items-center gap-2">
            <ShieldCheck className="h-5 w-5 text-teal-700" />
            <h2 className="font-display text-base font-semibold text-slate-900">Moteur réel — Supabase</h2>
          </div>
          <p className="mt-1 text-xs text-slate-500">Les règles affichées ici sont lues et modifiées sur le backend, avec les permissions du compte connecté.</p>
        </div>
        {connected && (
          <button type="button" onClick={handleSignOut} className="inline-flex items-center gap-2 self-start rounded-lg border border-slate-200 px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50">
            <LogOut className="h-3.5 w-3.5" /> Déconnexion
          </button>
        )}
      </div>

      {!configured ? (
        <div className="rounded-lg border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900">
          <p className="font-semibold">Configuration requise</p>
          <p className="mt-1 text-xs leading-relaxed">Ajoutez VITE_SUPABASE_URL et VITE_SUPABASE_ANON_KEY dans les variables d’environnement du frontend. N’utilisez jamais la clé service_role dans le navigateur.</p>
        </div>
      ) : !connected ? (
        <form onSubmit={handleSignIn} className="grid gap-3 sm:grid-cols-[1fr_1fr_auto] sm:items-end">
          <label className="block text-xs font-medium text-slate-700">Email du compte Supabase
            <input required type="email" autoComplete="username" value={email} onChange={(event) => setEmail(event.target.value)} className={inputClass} />
          </label>
          <label className="block text-xs font-medium text-slate-700">Mot de passe
            <input required type="password" autoComplete="current-password" value={password} onChange={(event) => setPassword(event.target.value)} className={inputClass} />
          </label>
          <button disabled={busy} type="submit" className="inline-flex items-center justify-center gap-2 rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white disabled:opacity-50">
            <LogIn className="h-4 w-4" /> Se connecter
          </button>
        </form>
      ) : (
        <>
          {workspace && (
            <>
              <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-teal-50 px-3 py-2 text-xs text-teal-900">
                <span>Organisation : <strong>{workspace.orgId}</strong> · rôle : {workspace.orgRole}</span>
                <button type="button" onClick={() => void refresh()} disabled={busy} className="inline-flex items-center gap-1 font-semibold disabled:opacity-50"><RefreshCw className="h-3.5 w-3.5" /> Actualiser</button>
              </div>
              <form onSubmit={handleCreate} className="flex flex-col gap-2 sm:flex-row">
                <input required minLength={2} maxLength={160} value={ruleName} onChange={(event) => setRuleName(event.target.value)} aria-label="Nom de la règle" className={inputClass} />
                <button disabled={busy} type="submit" className="inline-flex shrink-0 items-center justify-center gap-2 rounded-lg border border-teal-700 px-4 py-2.5 text-sm font-semibold text-teal-800 hover:bg-teal-50 disabled:opacity-50">
                  <Plus className="h-4 w-4" /> Créer un brouillon
                </button>
              </form>
              <div className="space-y-2">
                <h3 className="text-xs font-semibold uppercase tracking-wide text-slate-500">Règles enregistrées sur le serveur ({workspace.rules.length})</h3>
                {workspace.rules.length === 0 ? <p className="rounded-lg bg-slate-50 p-4 text-sm text-slate-500">Aucune règle dans cette organisation.</p> : workspace.rules.map((rule) => (
                  <article key={rule.id} className="flex flex-col gap-3 rounded-lg border border-slate-200 p-3 sm:flex-row sm:items-center sm:justify-between">
                    <div className="min-w-0">
                      <p className="text-sm font-semibold text-slate-900">{rule.name}</p>
                      <p className="mt-1 text-xs text-slate-500">{rule.trigger_type} → {rule.action_type}</p>
                      <p className="mt-1 text-[11px] text-slate-500">Statut : <strong>{rule.status}</strong> · Approbation humaine requise : oui</p>
                    </div>
                    <div className="flex shrink-0 gap-2">
                      {rule.status === 'active' ? (
                        <button disabled={busy} type="button" onClick={() => void handleRuleAction(rule.id, 'pause')} className="rounded-lg border border-slate-200 px-3 py-2 text-xs font-semibold text-slate-700 disabled:opacity-50">Suspendre</button>
                      ) : (
                        <button disabled={busy} type="button" onClick={() => void handleRuleAction(rule.id, 'activate')} className="rounded-lg bg-teal-700 px-3 py-2 text-xs font-semibold text-white disabled:opacity-50">Approuver et activer</button>
                      )}
                    </div>
                  </article>
                ))}
              </div>
              <div className="space-y-2">
                <h3 className="flex items-center gap-2 text-xs font-semibold uppercase tracking-wide text-slate-500"><Activity className="h-3.5 w-3.5" /> Exécutions réelles récentes</h3>
                {workspace.runs.length === 0 ? <p className="text-xs text-slate-500">Aucune exécution enregistrée.</p> : workspace.runs.map((run) => (
                  <div key={run.id} className="flex flex-wrap items-center justify-between gap-2 border-b border-slate-100 py-2 text-xs">
                    <span className="font-mono text-slate-600">{run.action_code}</span>
                    <span className="font-semibold text-slate-800">{run.status}</span>
                    <span className="text-slate-500">{run.result_code ?? run.error_code ?? '—'}</span>
                    <time className="text-slate-400">{new Date(run.created_at).toLocaleString('fr-FR')}</time>
                  </div>
                ))}
              </div>
            </>
          )}
          {!workspace && (
            <div className="flex items-center gap-2 text-sm text-slate-500"><RefreshCw className="h-4 w-4 animate-spin" /> Chargement de votre organisation…</div>
          )}
        </>
      )}

      {error && <p role="alert" className="rounded-lg border border-rose-200 bg-rose-50 px-3 py-2 text-xs text-rose-800">{error}</p>}
      {notice && <p role="status" className="rounded-lg border border-teal-200 bg-teal-50 px-3 py-2 text-xs text-teal-800">{notice}</p>}
      <p className="flex items-start gap-2 text-[11px] leading-relaxed text-slate-500"><LockKeyhole className="mt-0.5 h-3.5 w-3.5 shrink-0" /> Les clés secrètes ne sont jamais demandées. Les autorisations finales sont imposées par PostgreSQL/RLS et les RPC SECURITY DEFINER.</p>
    </section>
  );
};
