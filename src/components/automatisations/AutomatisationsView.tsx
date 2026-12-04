import React, { useState } from 'react';
import { AlertCircle, History, Plus, ShieldCheck, X } from 'lucide-react';
import { AutomationRule, DemoRepositoryState } from '../../types/domain';
import { formatRelativeTimestamp } from '../../utils/format';
import { SupabaseAutomationPanel } from './SupabaseAutomationPanel';

interface AutomatisationsViewProps {
  state: DemoRepositoryState;
  onToggleRule: (ruleId: string) => void;
  onCreateRule: (rule: AutomationRule) => void;
}

const fieldClass =
  'mt-1 w-full rounded-lg border border-slate-200 bg-white px-3 py-2.5 text-sm text-slate-800 outline-none transition focus:border-teal-600 focus:ring-2 focus:ring-teal-100';

export const AutomatisationsView: React.FC<AutomatisationsViewProps> = ({
  state,
  onToggleRule,
  onCreateRule,
}) => {
  const [confirmingRule, setConfirmingRule] = useState<AutomationRule | null>(null);
  const [builderOpen, setBuilderOpen] = useState(false);
  const [ruleName, setRuleName] = useState('Préparer une relance après qualification');
  const [notice, setNotice] = useState('');

  const handleRequestToggle = (rule: AutomationRule) => {
    if (!rule.enabled) setConfirmingRule(rule);
    else onToggleRule(rule.id);
  };

  const handleCreate = (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    const cleanName = ruleName.trim();
    if (cleanName.length < 5) {
      setNotice('Donnez un nom de règle contenant au moins 5 caractères.');
      return;
    }

    onCreateRule({
      id: `auto-${Date.now()}`,
      name: cleanName,
      trigger: 'Lorsqu’un prospect passe au statut « Qualifié »',
      action: 'Créer une tâche interne de relance à préparer par un membre de l’équipe',
      enabled: false,
      requirements: [
        'Modules CRM et Automatisations activés (requis en production)',
        'Approbateur disposant de la permission crm.leads.update',
        'Prospect toujours qualifié et non désinscrit au moment du traitement',
      ],
      safetyNotice:
        'Brouillon local uniquement : aucun email, WhatsApp, SMS ou appel n’est déclenché.',
    });
    setRuleName('Préparer une relance après qualification');
    setNotice('Règle enregistrée dans cette démonstration locale.');
    setBuilderOpen(false);
  };

  return (
    <div className="space-y-6">
      <SupabaseAutomationPanel />
      <div className="flex flex-col gap-4 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <div className="flex flex-wrap items-center gap-2">
            <h1 className="font-display text-2xl font-semibold tracking-tight text-slate-900">
              Centre d’automatisations
            </h1>
            <span className="rounded-full border border-amber-200 bg-amber-50 px-2.5 py-1 text-[10px] font-semibold uppercase tracking-wide text-amber-800">
              Mode démonstration
            </span>
          </div>
          <p className="mt-1 max-w-2xl text-sm text-slate-600">
            Préparez des règles simples, contrôlez leurs prérequis et gardez la décision d’activation entre les mains de votre équipe.
          </p>
        </div>
        <button
          type="button"
          onClick={() => { setBuilderOpen(true); setNotice(''); }}
          className="inline-flex items-center justify-center gap-2 rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white shadow-sm transition hover:bg-teal-800"
        >
          <Plus className="h-4 w-4" />
          Créer une règle
        </button>
      </div>

      <div className="grid gap-3 sm:grid-cols-3">
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs font-medium text-slate-500">Règles configurées</p>
          <p className="mt-1 text-2xl font-semibold tabular-nums text-slate-900">{state.automations.length}</p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs font-medium text-slate-500">Activées en démo</p>
          <p className="mt-1 text-2xl font-semibold tabular-nums text-teal-700">{state.automations.filter((rule) => rule.enabled).length}</p>
        </div>
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <p className="text-xs font-medium text-slate-500">Actions externes</p>
          <p className="mt-1 text-2xl font-semibold text-slate-900">0</p>
          <p className="mt-0.5 text-[11px] text-slate-500">Aucun envoi ou paiement automatisé</p>
        </div>
      </div>

      {notice && (
        <div role="status" className="rounded-lg border border-teal-200 bg-teal-50 px-4 py-3 text-sm text-teal-800">
          {notice}
        </div>
      )}

      <section className="space-y-3">
        <div className="flex items-center justify-between">
          <h2 className="font-display text-base font-semibold text-slate-900">Vos règles</h2>
          <span className="text-xs text-slate-500">Activation manuelle</span>
        </div>
        {state.automations.map((rule) => (
          <article key={rule.id} className="rounded-xl border border-slate-200 bg-white p-5">
            <div className="flex flex-col gap-4 sm:flex-row sm:items-start sm:justify-between">
              <div className="min-w-0 flex-1 space-y-2">
                <div className="flex items-center gap-2 text-xs">
                  <span className={`h-2 w-2 rounded-full ${rule.enabled ? 'bg-teal-500' : 'bg-slate-300'}`} />
                  <span className="font-semibold text-slate-600">
                    {rule.enabled ? 'ACTIVE EN DÉMO' : 'BROUILLON / INACTIVE'}
                  </span>
                </div>
                <h3 className="font-display text-base font-semibold text-slate-900">{rule.name}</h3>
                <div className="space-y-1 text-sm text-slate-600">
                  <p><strong className="text-slate-800">Quand :</strong> {rule.trigger}</p>
                  <p><strong className="text-slate-800">Alors :</strong> {rule.action}</p>
                </div>
                <div className="rounded-lg bg-slate-50 p-3">
                  <p className="mb-2 text-xs font-semibold text-slate-700">Contrôles à satisfaire</p>
                  <ul className="space-y-1.5 text-xs text-slate-600">
                    {rule.requirements.map((requirement, index) => (
                      <li key={index} className="flex items-start gap-2">
                        <ShieldCheck className="mt-0.5 h-3.5 w-3.5 shrink-0 text-teal-700" />
                        <span>{requirement}</span>
                      </li>
                    ))}
                  </ul>
                </div>
                <p className="flex items-start gap-2 text-xs text-amber-700">
                  <AlertCircle className="mt-0.5 h-3.5 w-3.5 shrink-0" />
                  <span>{rule.safetyNotice}</span>
                </p>
              </div>
              <button
                type="button"
                onClick={() => handleRequestToggle(rule)}
                className={`shrink-0 rounded-lg px-3.5 py-2 text-xs font-semibold transition ${rule.enabled ? 'border border-slate-200 bg-slate-100 text-slate-700 hover:bg-slate-200' : 'border border-teal-200 bg-white text-teal-800 hover:bg-teal-50'}`}
              >
                {rule.enabled ? 'Suspendre' : 'Activer en démo'}
              </button>
            </div>
          </article>
        ))}
      </section>

      <section className="rounded-xl border border-slate-200 bg-white">
        <div className="flex items-center gap-2 border-b border-slate-100 px-5 py-4">
          <History className="h-4 w-4 text-slate-500" />
          <h2 className="font-display text-base font-semibold text-slate-900">Journal de contrôle</h2>
        </div>
        {state.automationAudit.length === 0 ? (
          <p className="px-5 py-6 text-sm text-slate-500">Aucun événement enregistré.</p>
        ) : (
          <ul className="divide-y divide-slate-100">
            {state.automationAudit.map((entry) => (
              <li key={entry.id} className="flex flex-col gap-1 px-5 py-3.5 sm:flex-row sm:items-center sm:justify-between">
                <div className="text-xs">
                  <span className="font-semibold text-slate-900">{entry.ruleName}</span>
                  <span className="mx-1.5 text-slate-300">·</span>
                  <span className="font-mono text-slate-600">{entry.status}</span>
                  <p className="mt-0.5 text-slate-500">{entry.note}</p>
                </div>
                <span className="shrink-0 font-mono text-[11px] text-slate-400">
                  {formatRelativeTimestamp(entry.timestamp)}
                </span>
              </li>
            ))}
          </ul>
        )}
      </section>

      {builderOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/50 p-4" role="presentation">
          <form onSubmit={handleCreate} className="w-full max-w-lg rounded-2xl border border-slate-200 bg-white p-6 shadow-2xl" role="dialog" aria-modal="true" aria-labelledby="automation-builder-title">
            <div className="flex items-start justify-between gap-4">
              <div>
                <h2 id="automation-builder-title" className="font-display text-lg font-semibold text-slate-900">Nouvelle règle automatisée</h2>
                <p className="mt-1 text-xs text-slate-500">Un déclencheur et une action autorisée, sans configuration technique.</p>
              </div>
              <button type="button" onClick={() => setBuilderOpen(false)} aria-label="Fermer" className="rounded-lg p-1.5 text-slate-500 hover:bg-slate-100">
                <X className="h-5 w-5" />
              </button>
            </div>
            <label className="mt-5 block text-xs font-semibold text-slate-700">
              Nom de la règle
              <input autoFocus required minLength={5} maxLength={80} value={ruleName} onChange={(event) => setRuleName(event.target.value)} className={fieldClass} />
            </label>
            <div className="mt-4 rounded-xl border border-slate-200 p-4">
              <p className="text-[11px] font-semibold uppercase tracking-wide text-slate-500">Déclencheur</p>
              <p className="mt-1 text-sm font-medium text-slate-900">Un prospect devient qualifié</p>
              <p className="mt-1 text-xs text-slate-500">Événement CRM : crm.lead.qualified</p>
            </div>
            <div className="mt-3 rounded-xl border border-slate-200 p-4">
              <p className="text-[11px] font-semibold uppercase tracking-wide text-slate-500">Action autorisée</p>
              <p className="mt-1 text-sm font-medium text-slate-900">Créer une tâche interne de relance</p>
              <p className="mt-1 text-xs text-slate-500">Aucun message n’est envoyé. Un membre de l’équipe prépare la suite.</p>
            </div>
            <div className="mt-4 rounded-lg border border-amber-200 bg-amber-50 p-3 text-xs leading-relaxed text-amber-900">
              Cette interface est encore reliée aux données de démonstration locales. La règle ne sera pas transmise au moteur backend ni exécutée sur une organisation réelle.
            </div>
            <div className="mt-6 flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
              <button type="button" onClick={() => setBuilderOpen(false)} className="rounded-lg border border-slate-200 px-4 py-2.5 text-sm font-medium text-slate-700 hover:bg-slate-50">Annuler</button>
              <button type="submit" className="rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white hover:bg-teal-800">Enregistrer le brouillon</button>
            </div>
          </form>
        </div>
      )}

      {confirmingRule && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/50 p-4" role="presentation">
          <div className="w-full max-w-md rounded-xl border border-slate-200 bg-white p-6 shadow-xl" role="dialog" aria-modal="true" aria-labelledby="automation-confirm-title">
            <h3 id="automation-confirm-title" className="font-display text-base font-semibold text-slate-900">Confirmer l’activation en démo</h3>
            <p className="mt-2 text-sm leading-relaxed text-slate-600">
              « {confirmingRule.name} » sera uniquement activée dans les données locales de cette démonstration. Aucun événement backend ne sera consommé.
            </p>
            <div className="mt-5 flex justify-end gap-3">
              <button type="button" onClick={() => setConfirmingRule(null)} className="rounded-lg border border-slate-200 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50">Annuler</button>
              <button type="button" onClick={() => { onToggleRule(confirmingRule.id); setConfirmingRule(null); }} className="rounded-lg bg-teal-700 px-4 py-2 text-sm font-medium text-white hover:bg-teal-800">Confirmer</button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
