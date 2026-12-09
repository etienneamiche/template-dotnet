# Architecture — template-dotnet

## Vue d'ensemble

Un template Copier : `copier copy` écrit dans le `backend/` d'un projet harnessé une API .NET seule (sans front ni base), qui passe aussitôt ses contrôles. `copier update` y reporte ensuite les évolutions du template, sans toucher aux fichiers propres à l'app.

| Élément | Rôle |
|---|---|
| `copier.yml` | Questions (`project_name`, `port`), préfixe calculé (`namespace`), questions cachées (`has_frontend`, `postgres`, `auth`) et leurs refus, fichiers jamais écrasés (`_skip_if_exists` : `Program.cs`, `appsettings*.json`) |
| `template/` | Le contenu copié ; un fichier en `.jinja` reçoit les réponses, les autres sont copiés tels quels. Les dossiers `{{ namespace }}.*` prennent le nom de l'app |
| `scripts/test.ps1` | Génère un projet dans un dossier temporaire, y lance tous les contrôles et l'API ; essaie le test d'architecture et une mise à jour du template |

## Composants

Le back généré suit l'ADR 0001 de `services` :

- **`src/<App>.Api/Program.cs`** : `AddMarbleStudioDefaults`, `UseMarbleStudioDefaults`, `TimeProvider`, puis le groupe `/api` validé par `WithFluentValidation()`, où chaque fonctionnalité se branche par sa méthode `Map<Action>`.
- **`src/<App>.Api/Features/<Sujet>/<Action>/`** : une route (`<Action>Endpoint`), sa requête et sa réponse, son validateur, son traitement statique (`<Action>Handler.Handle`, qui renvoie un `ServiceResult`) et son fichier `.http`. Exemple : `Contact/SendMessage`.
- **`src/<App>.Api/Shared/`** : le code commun à plusieurs fonctionnalités, vide au départ.
- **`src/<App>.Contracts/`** : les types partagés avec le front, vide au départ.
- **`tests/<App>.Api.Tests/`** : `ArchitectureTests` (NetArchTest : une action ne dépend d'aucune autre, chaque type de `Features/` dans un dossier `<Sujet>/<Action>/`, `Data` réservé à `Features/` et `Shared/`, `Contracts` indépendant de l'app) et un fichier de tests d'intégration par fonctionnalité, sous `Features/`.

## Données

Pas de base (`postgres: false`) : la fonctionnalité d'exemple accepte le message sans le stocker. Les entrées sont les requêtes HTTP, validées à leur arrivée par FluentValidation.

## Décisions

Les décisions importantes sont consignées dans `docs/adr/`, une par fichier. L'architecture du back généré vient de l'ADR 0001 de `services` ; ses choix techniques sont expliqués dans le README.
