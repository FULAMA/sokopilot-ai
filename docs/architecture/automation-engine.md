# Moteur d'automatisation — fondation d'exécution

## État de cette tranche

Cette tranche sécurise le cycle de vie des règles et ajoute un historique serveur idempotent. Elle ne déclenche encore aucune action métier automatiquement. Les exécuteurs seront livrés séparément, après ajout d'un catalogue d'actions strictement autorisées et de tests par module.

## Règles

- La gestion des règles exige la permission sensible `automations.rules.manage`.
- Une règle est créée en état `draft`.
- Le navigateur ne peut pas activer une règle en modifiant directement son statut.
- L'activation passe par `activate_automation_rule`, qui vérifie l'identité, la permission, verrouille la règle et enregistre l'approbateur et l'horodatage.
- La pause passe par `pause_automation_rule`.
- Les règles actives ne sont pas modifiables directement ; elles doivent d'abord être mises en pause.
- Les permissions ne sont jamais héritées du métier ou du module déclencheur.

## Historique des exécutions

`automation_runs` conserve une ligne par exécution logique :
- organisation et règle ;
- événement déclencheur éventuel ;
- clé d'idempotence unique par organisation et règle ;
- code d'action, état, compteur de tentatives ;
- demandeur et approbateur ;
- horodatages de début et de fin ;
- codes de résultat ou d'erreur stables.

Aucun payload métier ni donnée personnelle n'est stocké dans cet historique. Les rôles navigateur disposent uniquement de la lecture tenant-scoped ; seuls les composants serveur de confiance peuvent écrire.

## États

- `queued` : exécution enregistrée, en attente de prise en charge.
- `awaiting_approval` : une validation humaine est nécessaire.
- `running` : un exécuteur serveur a pris en charge le travail.
- `succeeded` : action terminée.
- `failed` : échec récupérable ou à examiner.
- `cancelled` : exécution annulée.
- `dead_letter` : nombre maximal de tentatives atteint.

Les transitions seront contrôlées par des fonctions serveur dans la tranche d'exécution suivante. L'état seul ne constitue jamais une autorisation d'exécuter une action.

## Frontière de sécurité

La migration remplace les anciennes politiques de gestion basées uniquement sur `app_role` par la permission sensible du RBAC. Les règles, exécutions et modules restent tenant-scoped. L'historique est append-only depuis le navigateur. Aucun SQL dynamique, URL libre, script utilisateur ou nom de fonction arbitraire ne sera exécutable depuis `configuration`.

## Catalogue d'actions autorisées — migration 0009

La table `automation_action_catalog` est un registre versionné et allowlisté :
- code d'action et version ;
- module propriétaire ;
- permission RBAC requise, référencée dans `permission_catalog` ;
- niveau de risque (`low`, `medium`, `high`, `critical`) ;
- réversibilité ;
- politique d'approbation (`not_required`, `human`, `dual_control`) ;
- disponibilité (`planned`, `available`, `disabled`).

Les premières entrées CRM, Sales, Finance et Marketing sont volontairement `planned`. Le paiement est `disabled`, critique et soumis à une double validation. Aucune action n'est marquée `available` tant qu'un exécuteur serveur testé n'existe pas. Le catalogue est lisible par les utilisateurs authentifiés, mais modifiable uniquement par le rôle serveur. Les actions ne contiennent ni SQL, ni URL, ni script, ni nom de fonction fourni par l'utilisateur.

## Suite de livraison

1. Consommateur serveur qui crée les exécutions à partir d'événements versionnés.
2. Exécuteur allowlisté et transitions atomiques, idempotentes et auditées.
3. File d'approbation humaine et interface de suivi simple.
4. Tests de rejeu, concurrence, bail expiré, isolation tenant, permission insuffisante et refus d'action sensible.
