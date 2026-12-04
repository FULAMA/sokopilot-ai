# Catalogue des actions d'automatisation

## Objectif

Le catalogue est la liste centrale et versionnée des actions que le moteur pourra éventuellement exécuter. Une règle métier ne peut pas inventer une action, choisir une fonction SQL, fournir du code exécutable ou contourner le module propriétaire.

## Contrat d'une action

Chaque définition identifie :
- un code stable et une version ;
- un module propriétaire ;
- une permission RBAC issue de ce même module ;
- un niveau de risque ;
- la réversibilité ;
- le niveau d'approbation requis ;
- la disponibilité : `planned`, `available` ou `deprecated`.

Les définitions sont immuables. Toute évolution de comportement exige une nouvelle version. Les clients authentifiés peuvent consulter le catalogue actif, mais ne peuvent pas le modifier. Les écritures appartiennent au processus de livraison de confiance.

## Première sélection

| Action | Module propriétaire | Risque | Approbation | Disponibilité |
|---|---|---:|---|---|
| `crm.create_follow_up_draft` | CRM | Faible | Aucune | Planifiée |
| `crm.assign_lead_owner` | CRM | Modéré | Humaine | Planifiée |
| `sales.create_opportunity_from_qualified_lead` | Sales | Modéré | Aucune | Planifiée |
| `finance.create_invoice_draft_from_won_deal` | Finance | Élevé | Humaine | Planifiée |
| `marketing.prepare_campaign_draft` | Marketing | Modéré | Humaine | Planifiée |
| `inventory.create_replenishment_request` | Inventory | Modéré | Humaine | Planifiée |

Toutes les actions sont volontairement `planned` : le catalogue ne signifie pas qu'un exécuteur existe. L'exécution est refusée tant qu'une implémentation serveur dédiée et testée n'a pas été publiée.

## Règles de sécurité

- La permission doit appartenir au module propriétaire.
- Une action à risque élevé ou critique ne peut pas être déclarée sans approbation humaine.
- Les définitions sont immuables ; publier une nouvelle version plutôt que modifier une action existante.
- Les secrets, données personnelles et payloads métier ne sont pas stockés dans le catalogue.
- L'exécuteur devra revalider tenant, activation du module, permission, contrat d'événement, idempotence et approbation au moment de l'exécution.
- Aucun paiement, remboursement, émission de facture légale, publication ou envoi externe ne sera déclenché par cette première tranche.

## Suite

La première action candidate pour un exécuteur est `crm.create_follow_up_draft`. Elle doit créer un brouillon interne, sans envoyer de message, sans modifier le statut du prospect et sans accéder aux données d'un autre tenant. Elle reste indisponible jusqu'à la livraison de son consommateur serveur et de ses tests d'intégration.
