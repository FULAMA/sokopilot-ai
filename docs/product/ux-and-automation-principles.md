# Simplicité d'utilisation et automatisation maîtrisée

## Objectif produit

SokoPilot doit rendre les processus métier simples à exécuter, même lorsque leur orchestration technique est complexe. L'utilisateur agit selon son métier ; la plateforme coordonne les modules autorisés en arrière-plan.

## Principes UX non négociables

1. **Une tâche, un parcours clair** : privilégier une action principale et éviter les écrans qui exposent toute la complexité du système.
2. **Vues par métier** : chaque utilisateur voit ses tâches, indicateurs et alertes selon ses permissions et son contexte organisationnel.
3. **Saisie minimale** : préremplir les champs fiables, proposer des valeurs par défaut explicites, valider tôt et éviter les demandes répétées.
4. **Progressive disclosure** : masquer les options avancées jusqu'à ce qu'elles soient utiles.
5. **Continuité intermodules** : une action métier doit déclencher les suites nécessaires sans imposer à l'utilisateur de ressaisir les mêmes informations.
6. **Transparence** : afficher ce qui a été exécuté, ce qui attend une validation, ce qui a échoué et comment reprendre.
7. **Accessibilité opérationnelle** : libellés compréhensibles, états visibles, erreurs actionnables, interfaces utilisables sur mobile et avec une connectivité limitée.

## Modèle d'automatisation

Une automatisation est définie par :
- un déclencheur (événement métier versionné ou échéance planifiée) ;
- des conditions évaluées dans un contexte d'organisation ;
- une ou plusieurs actions autorisées ;
- une politique de validation et de délégation ;
- une clé d'idempotence ;
- une politique de retry et de traitement des erreurs ;
- une trace d'exécution consultable.

### Niveaux d'autonomie

- **Assistance** : analyser et préparer une action ; l'utilisateur décide.
- **Automatisation autorisée** : exécuter une action simple, réversible et préalablement autorisée.
- **Autonomie supervisée** : coordonner plusieurs modules, s'arrêter sur les exceptions et demander une validation pour les décisions sensibles.

Aucune règle d'automatisation ne peut élargir les permissions du déclencheur ou du propriétaire de l'action. Les contrôles tenant/RBAC/RLS restent obligatoires à chaque frontière de module.

## Garde-fous

- Pas de paiement, remboursement, engagement financier ou document légal définitif sans autorisation explicite.
- Pas de modification silencieuse de données sensibles.
- Pas de déclenchement en boucle : déduplication, limites d'exécution et détection de récursion.
- Pas de dépendance directe aux tables privées d'un autre module : API ou contrat d'événement versionné.
- Pas de perte d'événement : outbox transactionnelle, livraison durable, retry borné et dead-letter.
- Les consommateurs doivent être idempotents ; la livraison est au moins une fois.
- Les secrets et appels de service restent côté serveur.
- Toute exécution conserve organisation, acteur ou identité système, déclencheur, action, résultat et horodatage, sans journaliser de PII inutile.

## Premiers cas d'usage à valider

1. CRM qualifie un prospect → Sales prépare une opportunité.
2. Sales gagne une affaire → Finance prépare un brouillon de facture pour validation.
3. Une facture approche de son échéance → Finance prépare une relance, sans l'envoyer si une validation est requise.
4. Le stock passe sous un seuil → Achats prépare une proposition de réapprovisionnement.
5. Une tâche est créée → le système suggère le responsable selon règles d'affectation explicites.
6. Chaque matin → un résumé des tâches et exceptions est préparé selon les permissions de l'utilisateur.

## Critères d'acceptation UX

- Un nouvel utilisateur peut accomplir sa tâche principale sans connaître l'architecture des modules.
- Les champs obligatoires sont limités au strict nécessaire et leur utilité est compréhensible.
- Les erreurs indiquent une action de correction concrète.
- Une action transverse n'exige pas une double saisie.
- Les opérations automatiques sont visibles et explicables.
- Une action bloquée par permission ou validation indique clairement qui peut la débloquer.
- Les vues et actions respectent le rôle, l'organisation et les modules activés.

## Ordre de livraison

1. Stabiliser les contrats CRM → Sales → Finance et leurs tests.
2. Concevoir la navigation, les vues par métier, les actions rapides et les formulaires simplifiés.
3. Construire un moteur serveur d'automatisation avec journal d'exécution, politiques d'autorisation et supervision.
4. Ajouter les premiers workflows transverses, un par un, avec tests de sécurité et d'idempotence.
5. Mesurer le temps de réalisation des tâches, les erreurs de saisie, les abandons et les interventions manuelles avant d'élargir le périmètre.
