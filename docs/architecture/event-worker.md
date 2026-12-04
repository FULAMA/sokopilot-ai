# Worker serveur des événements

## Fonction

`supabase/functions/dispatch-events/index.ts` est le point d'entrée HTTP du worker. Il accepte uniquement POST et exige une clé secrète Supabase nommée **worker** via `@supabase/server@1.10.0` (`auth: "secret:worker"`). La vérification JWT de la passerelle est désactivée pour permettre l'authentification par clé secrète ; l'authentification est alors assurée dans le handler par le SDK.

Aucune clé secrète ni clé de service n'est intégrée au dépôt ou au frontend.

## Cycle d'exécution

1. Le worker réclame au maximum 25 livraisons, avec un bail de 300 secondes.
2. PostgreSQL attribue un jeton de bail unique via `claim_module_event_deliveries`.
3. Le routeur accepte uniquement deux contrats versionnés :
   - `finance + sales.deal.won + version 1` ;
   - `sales + crm.lead.qualified + version 1`.
4. Le consommateur SQL `consume_sales_deal_won` crée le brouillon Finance ; `consume_crm_lead_qualified` crée une opportunité Sales. Chaque consommateur marque sa livraison comme traitée dans la même transaction.
5. Une erreur de consommateur est transformée en code stable et transmise à `retry_module_event_delivery`.
6. Un contrat sans consommateur est réessayé puis placé en dead-letter selon la politique existante.
7. Un bail périmé n'est jamais acquitté ni réessayé par un ancien worker.

La migration 0007 ajoute l'émission transactionnelle de `crm.lead.qualified` lors de la qualification d'un prospect. Le payload ne contient aucune donnée personnelle : le consommateur Sales relit le prospect dans le contexte de son organisation. Une opportunité est créée une seule fois par prospect ; une valeur estimée nulle est autorisée tant que l'affaire n'est pas gagnée. Une affaire gagnée doit conserver un montant strictement positif pour pouvoir alimenter Finance.

Pour chaque organisation, les modules CRM et Sales doivent être activés et l'abonnement `sales / crm.lead.qualified` doit être activé dans `module_event_subscriptions`. Aucune souscription n'est ajoutée automatiquement.

Les payloads, erreurs SQL détaillées et identifiants clients ne sont pas renvoyés dans la réponse HTTP ni dans les logs applicatifs.

## Configuration à effectuer dans Supabase

1. Déployer la fonction `dispatch-events` depuis le dépôt.
2. Dans **Settings → API Keys**, créer une clé secrète nommée `worker`.
3. Ne jamais copier cette clé dans Vite, React, les variables `VITE_*`, ou un dépôt.
4. Configurer un ordonnanceur de confiance pour appeler `POST /functions/v1/dispatch-events` avec la clé dans l'en-tête `apikey`.
5. Surveiller les livraisons `failed` et `dead_letter` et définir une procédure de rejeu contrôlé.

La planification automatique par `pg_cron`/Vault n'est volontairement pas activée par une migration : les secrets et le projet Supabase cible ne sont pas configurés dans ce dépôt, et aucun changement hébergé n'a été autorisé. La documentation Supabase recommande l'utilisation de Vault pour les appels planifiés. Voir [Scheduling Edge Functions](https://supabase.com/docs/guides/functions/schedule-functions).

## Validation locale et CI

- `deno fmt --check supabase/functions`
- `deno lint supabase/functions`
- `deno check supabase/functions/dispatch-events/index.ts`
- `deno test --allow-none supabase/functions/_shared/event-worker_test.ts`

Le workflow GitHub exécute ces contrôles sur la branche du worker et la tranche CRM → Sales. Les tests unitaires utilisent un client RPC simulé ; les tests PostgreSQL couvrent les migrations 0001 à 0007 et les contrats Sales → Finance et CRM → Sales. Aucun déploiement hébergé n'est réalisé par cette PR.
