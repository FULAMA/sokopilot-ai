# Première tranche métier : Ventes → Finance

## Objectif

Cette tranche rend opérationnelle une première collaboration entre deux modules, sans couplage direct entre leurs tables métier.

- **Ventes** possède `sales_deals`.
- **Finance** possède `finance_invoice_drafts`.
- Le contrat intermodule est l'événement versionné `sales.deal.won`.
- Le producteur écrit l'événement dans `integration_outbox` dans la même transaction que le changement d'état de l'affaire.
- Le dispatcher crée une livraison distincte pour chaque abonné Finance activé.
- Le consommateur serveur `consume_sales_deal_won` vérifie le bail courant, crée un brouillon idempotent et accuse réception dans la même transaction.

## Cycle métier

1. Un utilisateur autorisé crée une affaire commerciale.
2. Le commercial marque l'affaire comme gagnée.
3. Le trigger écrit `sales.deal.won` dans l'outbox. L'identifiant de l'affaire sert de clé d'idempotence.
4. Si Finance est activé et abonné à cet événement, le dispatcher crée une livraison.
5. Un worker de confiance réclame la livraison et appelle `consume_sales_deal_won` avec son jeton de bail.
6. Finance reçoit un brouillon au statut `pending_review`.
7. Un utilisateur disposant de `finance.invoice_drafts.approve` peut approuver ou rejeter le brouillon.

## Frontières et sécurité

- Les affaires commerciales sont isolées par organisation et protégées par `sales.deals.*`.
- La lecture des brouillons Finance exige `finance.invoice_drafts.read`.
- La validation exige la permission sensible `finance.invoice_drafts.approve`; le rôle système manager ne la reçoit pas.
- Les navigateurs ne peuvent ni exécuter le consommateur ni insérer directement des brouillons.
- Le consommateur accepte uniquement une livraison Finance en cours avec son jeton de bail courant.
- L'unicité `(org_id, source_event_id)` empêche la création de doublons.
- Une affaire gagnée ne peut pas être rouverte ou réécrite.
- Le système crée une **demande de brouillon**, pas une facture légale. Les numéros de facture, règles fiscales, séquences comptables et émissions externes restent hors de cette tranche.

## Activation explicite

La migration ne force pas l'activation des modules. Pour un tenant donné, un administrateur doit activer `sales` et `finance`, puis enregistrer l'abonnement Finance à `sales.deal.won`. Aucun flux métier n'est activé implicitement.

## Ce qui reste à construire

Cette tranche fournit le contrat SQL et le consommateur atomique. Le worker d'exécution (Edge Function ou service serveur), son ordonnanceur, ses secrets serveur et son observabilité restent à implémenter. L'interface React utilise encore le stockage local de démonstration ; cette migration ne la connecte pas à Supabase.

## Validation

Le workflow PostgreSQL 16 applique la migration après 0001–0005 et exécute `supabase/tests/sales_finance_vertical_slice.sql` dans une base jetable. Le statut réel de cette validation doit être lu dans GitHub Actions ; aucun déploiement en production n'est impliqué.
