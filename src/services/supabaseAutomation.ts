export interface SupabaseSession {
  access_token: string;
  refresh_token: string;
  expires_at: number;
  user: { id: string; email?: string };
}

export interface LiveAutomationRule {
  id: string;
  name: string;
  trigger_type: string;
  action_type: string;
  status: 'draft' | 'active' | 'paused';
  requires_human_approval: boolean;
  created_at: string;
  approved_by: string | null;
  approved_at: string | null;
}

export interface LiveAutomationRun {
  id: string;
  rule_id: string;
  action_code: string;
  status: string;
  result_code: string | null;
  error_code: string | null;
  created_at: string;
  completed_at: string | null;
}

export interface LiveAutomationWorkspace {
  orgId: string;
  orgRole: string;
  rules: LiveAutomationRule[];
  runs: LiveAutomationRun[];
}

const SESSION_KEY = 'sokopilot_supabase_session_v1';

function config() {
  const env = (import.meta as ImportMeta & { env?: Record<string, string | undefined> }).env ?? {};
  const url = env.VITE_SUPABASE_URL?.replace(/\/$/, '');
  const anonKey = env.VITE_SUPABASE_ANON_KEY;
  if (!url || !anonKey) throw new Error('Configuration Supabase absente. Définissez VITE_SUPABASE_URL et VITE_SUPABASE_ANON_KEY.');
  return { url, anonKey };
}

function readSession(): SupabaseSession | null {
  try {
    const raw = sessionStorage.getItem(SESSION_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as SupabaseSession;
    if (!parsed.access_token || !parsed.refresh_token || !parsed.user?.id) return null;
    return parsed;
  } catch {
    return null;
  }
}

function saveSession(session: SupabaseSession | null) {
  if (session) sessionStorage.setItem(SESSION_KEY, JSON.stringify(session));
  else sessionStorage.removeItem(SESSION_KEY);
}

async function authRequest(path: string, body: Record<string, unknown>) {
  const { url, anonKey } = config();
  const response = await fetch(`${url}/auth/v1/${path}`, {
    method: 'POST',
    headers: { apikey: anonKey, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(typeof payload.msg === 'string' ? payload.msg : typeof payload.message === 'string' ? payload.message : 'Authentification Supabase impossible.');
  return payload;
}

export async function signInSupabase(email: string, password: string): Promise<SupabaseSession> {
  const payload = await authRequest('token?grant_type=password', { email: email.trim(), password });
  const session: SupabaseSession = {
    access_token: payload.access_token,
    refresh_token: payload.refresh_token,
    expires_at: Math.floor(Date.now() / 1000) + Number(payload.expires_in ?? 3600),
    user: { id: payload.user.id, email: payload.user.email },
  };
  if (!session.access_token || !session.refresh_token || !session.user.id) throw new Error('Réponse de session Supabase invalide.');
  saveSession(session);
  return session;
}

export function signOutSupabase() {
  const session = readSession();
  saveSession(null);
  if (!session) return;
  const { url, anonKey } = config();
  void fetch(`${url}/auth/v1/logout`, {
    method: 'POST',
    headers: { apikey: anonKey, Authorization: `Bearer ${session.access_token}` },
  }).catch(() => undefined);
}

async function getValidSession(): Promise<SupabaseSession> {
  let session = readSession();
  if (!session) throw new Error('Connectez-vous à votre espace Supabase.');
  if (session.expires_at > Math.floor(Date.now() / 1000) + 60) return session;

  const payload = await authRequest('token?grant_type=refresh_token', { refresh_token: session.refresh_token });
  session = {
    access_token: payload.access_token,
    refresh_token: payload.refresh_token,
    expires_at: Math.floor(Date.now() / 1000) + Number(payload.expires_in ?? 3600),
    user: { id: payload.user.id, email: payload.user.email },
  };
  saveSession(session);
  return session;
}

async function api<T>(path: string, init: RequestInit = {}): Promise<T> {
  const { url, anonKey } = config();
  const session = await getValidSession();
  const response = await fetch(`${url}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: anonKey,
      Authorization: `Bearer ${session.access_token}`,
      'Content-Type': 'application/json',
      ...(init.headers ?? {}),
    },
  });
  const payload = await response.json().catch(() => null);
  if (!response.ok) {
    if (response.status === 401) saveSession(null);
    const message = payload && typeof payload.message === 'string' ? payload.message : 'La requête Supabase a échoué.';
    throw new Error(message);
  }
  return payload as T;
}

export async function loadLiveAutomationWorkspace(): Promise<LiveAutomationWorkspace> {
  const session = await getValidSession();
  const memberships = await api<Array<{ org_id: string; role: string }>>(
    `organization_memberships?select=org_id,role&user_id=eq.${encodeURIComponent(session.user.id)}&is_active=eq.true&order=joined_at.asc`,
  );
  if (!memberships.length) throw new Error('Aucune organisation active n’est associée à ce compte.');
  if (memberships.length > 1) throw new Error('Ce compte appartient à plusieurs organisations. La sélection d’espace doit être configurée avant toute action.');
  const orgId = memberships[0].org_id;
  const [rules, runs] = await Promise.all([
    api<LiveAutomationRule[]>(
      `automation_rules?select=id,name,trigger_type,action_type,status,requires_human_approval,created_at,approved_by,approved_at&org_id=eq.${encodeURIComponent(orgId)}&order=created_at.desc`,
    ),
    api<LiveAutomationRun[]>(
      `automation_runs?select=id,rule_id,action_code,status,result_code,error_code,created_at,completed_at&org_id=eq.${encodeURIComponent(orgId)}&order=created_at.desc&limit=30`,
    ),
  ]);
  return { orgId, orgRole: memberships[0].role, rules, runs };
}

export async function createLiveAutomationRule(orgId: string, name: string) {
  const result = await api<LiveAutomationRule[]>('automation_rules?select=id,name,trigger_type,action_type,status,requires_human_approval,created_at,approved_by,approved_at', {
    method: 'POST',
    headers: { Prefer: 'return=representation' },
    body: JSON.stringify({
      org_id: orgId,
      name: name.trim(),
      trigger_type: 'crm.lead.qualified',
      action_type: 'crm.create_follow_up_draft',
      status: 'draft',
      requires_human_approval: true,
      configuration: {},
    }),
  });
  if (!result?.[0]) throw new Error('La règle n’a pas été retournée par Supabase.');
  return result[0];
}

export async function activateLiveAutomationRule(ruleId: string) {
  return api<boolean>('rpc/activate_automation_rule', {
    method: 'POST',
    body: JSON.stringify({ p_rule_id: ruleId }),
  });
}

export async function pauseLiveAutomationRule(ruleId: string) {
  return api<boolean>('rpc/pause_automation_rule', {
    method: 'POST',
    body: JSON.stringify({ p_rule_id: ruleId }),
  });
}

export function hasSupabaseBrowserConfig() {
  const env = (import.meta as ImportMeta & { env?: Record<string, string | undefined> }).env ?? {};
  return Boolean(env.VITE_SUPABASE_URL && env.VITE_SUPABASE_ANON_KEY);
}

export function hasStoredSupabaseSession() {
  return Boolean(readSession());
}
