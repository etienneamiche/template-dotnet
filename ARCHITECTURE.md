# Architecture — template-dotnet

## Vue d'ensemble

Un template Copier : `copier copy` écrit dans le `backend/` d'un projet harnessé une API .NET, seule ou avec un front qui lit sa spécification OpenAPI (`has_frontend`), avec ou sans base Postgres (`postgres`), avec ou sans authentification (`auth`), qui passe aussitôt ses contrôles. `copier update` y reporte ensuite les évolutions du template, sans toucher aux fichiers propres à l'app.

| Élément | Rôle |
|---|---|
| `copier.yml` | Questions (`project_name`, `port`), préfixe calculé (`namespace`), questions de liaison enregistrées (`has_frontend`, `postgres`, `db_port`, `auth`) et leurs refus, nom de base calculé (`db_name`), fichiers jamais écrasés (`_skip_if_exists` : `Program.cs`, `appsettings*.json`, `openapi.json`) |
| `template/` | Le contenu copié ; un fichier en `.jinja` reçoit les réponses, les autres sont copiés tels quels. Les dossiers `{{ namespace }}.*` prennent le nom de l'app |
| `scripts/test.ps1` | Génère un projet dans un dossier temporaire, y lance tous les contrôles et l'API ; essaie le test d'architecture et une mise à jour du template ; avec chaque valeur d'`auth`, en utilisateur fictif ; avec `postgres`, contre un vrai Postgres (Docker) et le `db.ps1` du harness ; construit et lance les images |

## Composants

Le back généré suit l'ADR 0001 de `services` :

- **`openapi.json`** : la spécification OpenAPI de l'API, écrite par son build (`Microsoft.Extensions.ApiDescription.Server`, réglé dans le `.csproj` de l'API). Le front en tire son client.
- **`src/<App>.Api/Program.cs`** : `AddMarbleStudioDefaults`, `UseMarbleStudioDefaults`, `TimeProvider`, puis le groupe `/api` validé par `WithFluentValidation()`, où chaque fonctionnalité se branche par sa méthode `Map<Action>`.
- **`src/<App>.Api/Features/<Sujet>/<Action>/`** : une route (`<Action>Endpoint`), sa requête et sa réponse, son validateur, son traitement statique (`<Action>Handler.Handle`, qui renvoie un `ServiceResult`) et son fichier `.http`. Exemple : `Contact/SendMessage`.
- **`src/<App>.Api/Shared/`** : le code commun à plusieurs fonctionnalités ; vide au départ, sauf avec `postgres` : `DatabaseExtensions` (contexte EF sur `ConnectionStrings:Default`, exigée sauf pendant l'écriture d'`openapi.json` au build, contrôle de la base sur `/ready` seulement, avec un délai). Avec `auth` : `Permissions` (les permissions de l'app et la table des rôles, passée à `UseAuthentication`) et, pour `oidc`, `AuthenticationExtensions` (un mode sans réglage pendant l'écriture d'`openapi.json` au build). Le mode est dans `appsettings.json`, l'utilisateur et l'annuaire fictifs du poste dans `appsettings.Local.json`.
- **`Dockerfile`** : l'image de l'API (`aspnet` *chiseled*, non-root), construite depuis `backend/` seul, sans les réglages du poste (`.dockerignore`). Avec `postgres`, **`Dockerfile.migrations`** : le migrateur commun et les scripts de `db/migrations/`.
- **`src/<App>.Contracts/`** : les types partagés avec le front, vide au départ.
- **`src/<App>.Data/`** (`postgres`) : le DbContext et les entités, générés dans `Generated/` par le scaffold, jamais modifiés à la main.
- **`tests/<App>.Api.Tests/`** : `ArchitectureTests` (NetArchTest : une action ne dépend d'aucune autre, chaque type de `Features/` dans un dossier `<Sujet>/<Action>/`, `Data` réservé à `Features/` et `Shared/`, `Contracts` indépendant de l'app) et un fichier de tests d'intégration par fonctionnalité, sous `Features/`. Avec `postgres` : `ApiFactory` (l'API sur la base de test) et `ReadinessTests` (`/ready` à 200, à 503 base injoignable ou muette dans le délai, `/healthz` toujours à 200, refus de démarrer sans chaîne de connexion). Avec `auth` : `ApiFactory.CreateClientAs` (un client connecté par les en-têtes du mode `ForwardAuth`) et `AuthenticationTests` (mode conforme à la réponse `auth`, 401, 403, `/api/me`, impersonation avec l'annuaire local).

## Données

Les entrées sont les requêtes HTTP, validées à leur arrivée par FluentValidation.

- **Sans base** (`postgres: false`) : la fonctionnalité d'exemple accepte le message sans le stocker.
- **Avec `postgres`** : le schéma est défini en SQL dans `db/migrations/` (`0001.0.create-contact-message.sql`), appliqué par le migrateur commun de `libs` (image GHCR, figée dans `compose.yaml`) que lance `scripts/db.ps1` du harness. `compose.yaml` déclare le Postgres local (127.0.0.1, `db_port`, sans mot de passe) et ce migrateur. Le code EF de `Data/Generated/` en est le scaffold ; l'exemple y enregistre le message (`contact_message`). Les tests d'intégration visent `<base>_test`, recréée par `db.ps1 reset -Database <base>_test`.

## Décisions

Les décisions importantes sont consignées dans `docs/adr/`, une par fichier. L'architecture du back généré vient de l'ADR 0001 de `services` ; ses choix techniques sont expliqués dans le README.
