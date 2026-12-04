# SokoPilot — RBAC et communication inter-modules

## Décision d'architecture
SokoPilot adopte un monolithe modulaire avec intégration événementielle. Chaque module possède ses tables, invariants et services applicatifs. Aucun module ne lit ou ne modifie directement les tables d'un autre module. Les échanges synchrones passent par des contrats d'API internes ; les réactions asynchrones passent par des événements métier versionnés.

## Autorisation
- Le profil métier décrit le travail d'une personne.
- Le rôle organisationnel définit ses capacités dans un tenant.
- La permission décrit une action précise sur une ressource d'un module.
- L'activation de module détermine si l'organisation a droit à la fonctionnalité.
La migration 0004 ajoute un catalogue de permissions, des rôles personnalisables par organisation, des permissions par rôle et plusieurs rôles de sécurité par membre. Les rôles historiques owner/manager/sales sont matérialisés comme rôles système. Le profil métier ne donne jamais de permission.
Les politiques historiques ne sont pas encore remplacées. Chaque module migrera vers private.has_permission uniquement avec des tests démontrant un accès équivalent ou plus restrictif.

## Communication entre modules
1. Un module est propriétaire de ses données et règles métier.
2. Pas d'accès SQL direct aux tables d'un autre module.
3. API interne synchrone si une réponse immédiate est nécessaire.
4. Événement métier après la réalisation d'un fait métier.
5. Contrat stable et versionné ; une rupture de payload exige une nouvelle version ou un nouvel événement.
6. Payload minimal : identifiants et faits nécessaires, jamais une copie complète du dossier.
7. Métadonnées : org_id, producer_module, aggregate_type/id, correlation_id, causation_id optionnel, idempotency_key tenant-scoped.
8. Chaque consommateur est idempotent ; les doublons ne doivent pas produire deux effets.
9. Aucun événement ni abonnement ne traverse les tenants.
10. Le consommateur vérifie l'activation du module et ses propres droits avant tout effet.

## Outbox transactionnelle
Le producteur écrit le changement métier et l'événement dans la même transaction. Un worker serveur de confiance réclame les événements prêts avec FOR UPDATE SKIP LOCKED, un verrou à durée limitée, des lots bornés, des reprises avec backoff et une file dead-letter. La livraison est au moins une fois, pas exactement une fois ; l'idempotence est obligatoire.
La migration fournit le catalogue, les abonnements, le stockage outbox, l'immutabilité de l'enveloppe et l'accès réservé au service role. Le worker et les consommateurs applicatifs ne sont pas encore implémentés.

## Exemple
Quand Ventes clôture une vente, il publie sales.deal.won. Finance peut préparer un brouillon de facture ; Stock peut vérifier la disponibilité ; Analytique peut actualiser ses projections. Aucun paiement comptabilisé, mouvement de stock ou envoi externe n'est déclenché implicitement : ces effets exigent une règle métier explicite et éventuellement une validation humaine.

## Sécurité
- RLS sur toutes les tables exposées.
- Vérification d'appartenance active à l'organisation dans le prédicat de permission.
- Outbox inaccessible aux clients navigateur.
- Rejet des clés JSON ressemblant à des secrets.
- Ne pas publier de jetons, mots de passe, données médicales ou informations personnelles inutiles.
- Les connecteurs externes ne reçoivent que des payloads minimisés et autorisés côté serveur.
