import { useEffect, useState, type FormEvent } from 'react';
import { ArrowLeft, Check, LockKeyhole, ShieldCheck, X } from 'lucide-react';

type Session = {
  access_token: string;
  refresh_token: string;
  expires_at: number;
  user?: { id: string; email?: string };
};
type Authorization = {
  authorization_id?: string;
  redirect_uri?: string;
  scope?: string;
  client?: { id?: string; name?: string; uri?: string; logo_uri?: string };
  redirect_url?: string;
};
const SESSION_KEY = 'sokopilot_oauth_consent_session_v1';

function config() {
  const url = import.meta.env.VITE_SUPABASE_URL?.replace(/\/$/, '');
  const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) throw new Error('Configuration Supabase absente : VITE_SUPABASE_URL et VITE_SUPABASE_PUBLISHABLE_KEY sont requis.');
  return { url, key };
}
async function request<T>(path: string, method: 'GET' | 'POST', session?: Session, body?: unknown): Promise<T> {
  const { url, key } = config();
  const response = await fetch(`${url}/auth/v1${path}`, {
    method,
    headers: {
      apikey: key,
      ...(session ? { Authorization: `Bearer ${session.access_token}` } : {}),
      ...(body ? { 'Content-Type': 'application/json' } : {}),
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.message || data.msg || 'La requête Supabase Auth a échoué.');
  return data as T;
}
function storedSession(): Session | null {
  try {
    const value = sessionStorage.getItem(SESSION_KEY);
    if (!value) return null;
    const session = JSON.parse(value) as Session;
    return session.access_token && session.refresh_token && session.expires_at ? session : null;
  } catch { return null; }
}
async function validSession(): Promise<Session | null> {
  let session = storedSession();
  if (!session) return null;
  if (session.expires_at <= Math.floor(Date.now() / 1000) + 30) {
    try {
      const refreshed = await request<Omit<Session, 'expires_at'> & { expires_in: number }>(
        '/token?grant_type=refresh_token', 'POST', undefined, { refresh_token: session.refresh_token },
      );
      session = { ...refreshed, expires_at: Math.floor(Date.now() / 1000) + refreshed.expires_in };
      sessionStorage.setItem(SESSION_KEY, JSON.stringify(session));
    } catch {
      sessionStorage.removeItem(SESSION_KEY);
      return null;
    }
  }
  try {
    await request('/user', 'GET', session);
    return session;
  } catch {
    sessionStorage.removeItem(SESSION_KEY);
    return null;
  }
}

export function OAuthConsentPage() {
  const authorizationId = new URLSearchParams(window.location.search).get('authorization_id');
  const [session, setSession] = useState<Session | null>(null);
  const [details, setDetails] = useState<Authorization | null>(null);
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [decision, setDecision] = useState<'approve' | 'deny' | null>(null);

  async function loadDetails(current: Session) {
    if (!authorizationId) throw new Error('authorization_id manquant.');
    const data = await request<Authorization>(
      `/oauth/authorizations/${encodeURIComponent(authorizationId)}`, 'GET', current,
    );
    if (data.redirect_url) {
      window.location.assign(data.redirect_url);
      return;
    }
    if (!data.authorization_id || !data.client) throw new Error('La demande OAuth retournée par Supabase est incomplète.');
    setDetails(data);
  }

  useEffect(() => {
    let active = true;
    (async () => {
      try {
        if (!authorizationId) throw new Error('Requête OAuth invalide : authorization_id manquant.');
        const current = await validSession();
        if (!active) return;
        setSession(current);
        if (current) await loadDetails(current);
      } catch (cause) {
        if (active) setError(cause instanceof Error ? cause.message : 'Impossible de charger la demande OAuth.');
      } finally {
        if (active) setLoading(false);
      }
    })();
    return () => { active = false; };
  }, [authorizationId]);

  async function login(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError('');
    try {
      const result = await request<Omit<Session, 'expires_at'> & { expires_in: number }>(
        '/token?grant_type=password', 'POST', undefined, { email: email.trim(), password },
      );
      const current: Session = { ...result, expires_at: Math.floor(Date.now() / 1000) + result.expires_in };
      sessionStorage.setItem(SESSION_KEY, JSON.stringify(current));
      setSession(current);
      setPassword('');
      await loadDetails(current);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Connexion impossible.');
    } finally { setBusy(false); }
  }

  async function decide(action: 'approve' | 'deny') {
    if (!session || !authorizationId || busy) return;
    setBusy(true);
    setDecision(action);
    setError('');
    try {
      const result = await request<{ redirect_url: string }>(
        `/oauth/authorizations/${encodeURIComponent(authorizationId)}/consent`,
        'POST', session, { action },
      );
      if (!result.redirect_url) throw new Error('Supabase n’a pas retourné d’URL de redirection.');
      window.location.assign(result.redirect_url);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'La décision OAuth n’a pas pu être enregistrée.');
      setBusy(false);
      setDecision(null);
    }
  }

  function changeAccount() {
    sessionStorage.removeItem(SESSION_KEY);
    setSession(null);
    setDetails(null);
    setError('');
  }

  const scopes = details?.scope?.split(/\s+/).filter(Boolean) ?? [];

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-10 text-slate-100">
      <div className="mx-auto flex min-h-[80vh] max-w-xl flex-col justify-center">
        <a href="/" className="mb-8 inline-flex items-center gap-2 text-sm text-slate-400 hover:text-white">
          <ArrowLeft size={16} /> Retour à SokoPilot
        </a>
        <section className="overflow-hidden rounded-3xl border border-slate-800 bg-slate-900 shadow-2xl">
          <header className="border-b border-slate-800 px-7 py-6">
            <div className="mb-5 flex h-12 w-12 items-center justify-center rounded-2xl bg-teal-400/10 text-teal-300">
              <ShieldCheck size={25} />
            </div>
            <p className="text-xs font-semibold uppercase tracking-[0.2em] text-teal-300">SokoPilot · Autorisation sécurisée</p>
            <h1 className="mt-2 text-2xl font-bold">Connexion à votre espace</h1>
            <p className="mt-2 text-sm leading-6 text-slate-400">Vérifiez l’application demandeuse et choisissez explicitement de l’autoriser ou de refuser son accès.</p>
          </header>
          <div className="space-y-6 px-7 py-7">
            {loading ? <p className="text-sm text-slate-400">Vérification de la session et de la demande…</p> : session && !details && error ? (
              <div className="space-y-4">
                <p role="alert" className="rounded-xl border border-rose-500/30 bg-rose-500/10 p-4 text-sm text-rose-200">{error}</p>
                <button onClick={() => { setError(''); setBusy(true); loadDetails(session).catch(cause => setError(cause instanceof Error ? cause.message : 'Chargement impossible.')).finally(() => setBusy(false)); }}
                  disabled={busy} className="w-full rounded-xl bg-teal-400 px-4 py-3 font-semibold text-slate-950 disabled:opacity-50">
                  {busy ? 'Chargement…' : 'Réessayer'}
                </button>
                <button onClick={changeAccount} className="w-full rounded-xl border border-slate-700 px-4 py-3 text-sm text-slate-200 hover:bg-slate-800">Changer de compte</button>
              </div>
            ) : !session ? (
              <form onSubmit={login} className="space-y-4">
                <div>
                  <label htmlFor="oauth-email" className="mb-2 block text-sm font-medium text-slate-300">Adresse e-mail</label>
                  <input id="oauth-email" type="email" autoComplete="username" required value={email} onChange={e => setEmail(e.target.value)}
                    className="w-full rounded-xl border border-slate-700 bg-slate-950 px-4 py-3 text-sm outline-none focus:border-teal-400" placeholder="vous@entreprise.com" />
                </div>
                <div>
                  <label htmlFor="oauth-password" className="mb-2 block text-sm font-medium text-slate-300">Mot de passe</label>
                  <input id="oauth-password" type="password" autoComplete="current-password" required value={password} onChange={e => setPassword(e.target.value)}
                    className="w-full rounded-xl border border-slate-700 bg-slate-950 px-4 py-3 text-sm outline-none focus:border-teal-400" placeholder="Votre mot de passe" />
                </div>
                {error && <p role="alert" className="rounded-xl border border-rose-500/30 bg-rose-500/10 p-3 text-sm text-rose-200">{error}</p>}
                <button disabled={busy} className="w-full rounded-xl bg-teal-400 px-4 py-3 font-semibold text-slate-950 disabled:opacity-50">{busy ? 'Connexion…' : 'Se connecter'}</button>
                <p className="text-xs leading-5 text-slate-500">Les identifiants sont envoyés directement à Supabase Auth. Le mot de passe n’est pas conservé dans le navigateur.</p>
              </form>
            ) : details ? (
              <>
                <div className="rounded-2xl border border-slate-700 bg-slate-950/70 p-5">
                  <div className="flex items-start gap-3">
                    {details.client?.logo_uri ? <img src={details.client.logo_uri} alt="" className="h-11 w-11 rounded-xl object-cover" /> :
                      <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-slate-800 text-teal-300"><LockKeyhole size={20} /></div>}
                    <div className="min-w-0">
                      <p className="text-xs text-slate-500">Application demandeuse</p>
                      <h2 className="mt-1 break-words text-lg font-semibold">{details.client?.name ?? 'Application inconnue'}</h2>
                      {details.client?.uri && <p className="mt-1 break-all text-xs text-slate-400">{details.client.uri}</p>}
                    </div>
                  </div>
                  <div className="mt-5 border-t border-slate-800 pt-4">
                    <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">URI de redirection enregistrée</p>
                    <p className="mt-2 break-all text-sm text-slate-300">{details.redirect_uri}</p>
                  </div>
                  {scopes.length > 0 && <div className="mt-5 border-t border-slate-800 pt-4">
                    <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">Scopes OAuth demandés</p>
                    <ul className="mt-2 flex flex-wrap gap-2">{scopes.map(scope => <li key={scope} className="rounded-lg bg-slate-800 px-3 py-1.5 text-xs">{scope}</li>)}</ul>
                  </div>}
                </div>
                <div className="space-y-3">
                  <p className="text-sm font-semibold">Accès fonctionnel demandé</p>
                  <div className="flex gap-3 rounded-xl bg-teal-400/5 p-4"><Check size={18} className="mt-0.5 shrink-0 text-teal-300" /><p className="text-sm leading-6 text-slate-300">Consultation des organisations auxquelles votre compte appartient, de votre rôle, des secteurs configurés et des modules activés.</p></div>
                  <div className="flex gap-3 rounded-xl bg-slate-800/70 p-4"><LockKeyhole size={18} className="mt-0.5 shrink-0 text-slate-400" /><p className="text-sm leading-6 text-slate-300">Les outils MCP actuels sont en lecture seule. Aucun ajout, aucune modification ni suppression de données.</p></div>
                  <p className="text-xs leading-5 text-slate-500">Les scopes OAuth affichés concernent l’identité standard. Les droits sur les données restent contrôlés par les politiques RLS de SokoPilot.</p>
                </div>
                {error && <p role="alert" className="rounded-xl border border-rose-500/30 bg-rose-500/10 p-3 text-sm text-rose-200">{error}</p>}
                <div className="grid gap-3 sm:grid-cols-2">
                  <button onClick={() => decide('deny')} disabled={busy} className="inline-flex items-center justify-center gap-2 rounded-xl border border-slate-700 px-4 py-3 text-sm font-semibold hover:bg-slate-800 disabled:opacity-50"><X size={17} />{busy && decision === 'deny' ? 'Refus…' : 'Refuser'}</button>
                  <button onClick={() => decide('approve')} disabled={busy} className="inline-flex items-center justify-center gap-2 rounded-xl bg-teal-400 px-4 py-3 text-sm font-semibold text-slate-950 hover:bg-teal-300 disabled:opacity-50"><Check size={17} />{busy && decision === 'approve' ? 'Autorisation…' : 'Autoriser l’accès'}</button>
                </div>
                <div className="flex items-center justify-between border-t border-slate-800 pt-4 text-xs text-slate-500">
                  <span>Connecté : {session.user?.email ?? 'Compte Supabase'}</span>
                  <button onClick={changeAccount} className="underline underline-offset-4 hover:text-slate-300">Changer de compte</button>
                </div>
              </>
            ) : error ? <p role="alert" className="rounded-xl border border-rose-500/30 bg-rose-500/10 p-4 text-sm text-rose-200">{error}</p> : <p className="text-sm text-slate-400">Chargement de la demande…</p>}
          </div>
        </section>
        <p className="mt-6 text-center text-xs text-slate-600">Accès délégué, consentement explicite et isolation des organisations.</p>
      </div>
    </main>
  );
}
