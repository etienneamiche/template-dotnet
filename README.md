# template-dotnet

Template [Copier](https://copier.readthedocs.io/) du back .NET de l'écosystème `services`. Il génère dans `backend/` une API qui démarre, passe ses contrôles et suit l'ADR 0001 de `services` : minimal APIs, organisées en tranches verticales.

## Générer un back

Depuis la racine d'un projet qui a reçu le harness avec le module `dotnet` :

```powershell
copier copy <chemin-ou-url-de-template-dotnet> backend
pwsh -NoProfile -File scripts/launch.ps1
```

`scripts/launch.ps1`, posé par le harness, lance l'unique projet `backend/src/*.Api` en `dotnet watch`, dans l'environnement `Local`. Le back lit la config d'analyse du harness dans `../.harness/modules/dotnet/analyzers.globalconfig` : il vit dans le `backend/` d'un projet harnessé, pas seul.

Plus tard, `copier update -a .copier-answers.dotnet.yml` dans `backend/` reporte les évolutions du template. `Program.cs`, les `appsettings*.json` et `openapi.json`, que l'app modifie toujours (le dernier par son build), ne sont jamais écrasés. Copier les recrée s'ils ont été supprimés : une app sans `openapi.json` reçoit celui de l'exemple, que son build suivant remplace. Les autres fichiers venus du template suivent la fusion de Copier : une modification de l'app est conservée, et un fichier supprimé, comme la fonctionnalité d'exemple une fois remplacée, ne revient pas. Les fonctionnalités de l'app ne sont pas dans le template : une mise à jour ne les touche pas.

**Une app en `forward-auth` générée avec `MarbleStudio.Hosting` 0.4** lit, après cette mise à jour, les en-têtes d'Authelia au lieu de ceux d'Authentik. Avant de la déployer, vérifie que le middleware *forward-auth* de Traefik publie les quatre en-têtes `Remote-User`, `Remote-Name`, `Remote-Email` et `Remote-Groups` : c'est ainsi que leurs valeurs remplacent celles du client, qui pourrait sinon poser lui-même `Remote-Groups` et s'accorder un rôle. Sans `Remote-User`, l'API répond 401 à tout le monde. Quel que soit `auth`, remplace aussi les en-têtes `X-authentik-*` que l'app aurait écrits dans ses propres tests.

## Options

| Question | Valeurs | Effet |
|---|---|---|
| `project_name` | minuscules, chiffres, tirets | Préfixe des projets et des espaces de noms, en PascalCase (`facture-pro` → `FacturePro.Api`). Par défaut, le dossier parent |
| `port` | entier de 1024 à 65535 | Port de l'API en local, dans `launchSettings.json` et les fichiers `.http` (5080 par défaut) |

En interactif, garder les valeurs par défaut des questions de liaison (`has_frontend`, `postgres`, `db_port`, `auth`) : un back relié à un front ou à une base se crée par `services`, qui les passe par `--data`.

Les questions de liaison relient les briques entre elles ; `services` les passe par `--data` :

| Question de liaison | Valeurs | Effet |
|---|---|---|
| `postgres` | `false` (défaut) · `true` | Une base Postgres locale, ses migrations SQL et son code EF généré (voir « Avec `postgres` ») |
| `db_port` | entier de 1024 à 65535 | Port de Postgres en local, publié sur 127.0.0.1 (5432 par défaut) ; avec `postgres` seulement |
| `has_frontend` | `false` (défaut) · `true` | Sans effet sur le back : le front lit `openapi.json` et passe, en local, par le proxy de Vite vers `/api` (pas de CORS) |
| `auth` | `none` (défaut) · `forward-auth` · `oidc` | Utilisateur connecté exigé, rôles et permissions (voir « Avec `auth` »). Se choisit à la création |

Avec `postgres`, le nom de l'app fait 58 caractères au plus (la base de test, `<base>_test`, reste un identifiant Postgres). Ces réponses sont enregistrées dans `.copier-answers.dotnet.yml` : `copier update` les reprend sans `--data`, et rend avec elles l'ancienne et la nouvelle version de sa fusion. Un projet créé avant v0.4.0 ne les a pas. L'ancien rendu de la fusion ne lit que le fichier de réponses : sans elles, il part de leurs valeurs par défaut. Une mise à jour sans elles enregistrerait `postgres: false` et `has_frontend: false` sans rien signaler, et les mises à jour suivantes ne feraient plus évoluer la partie base. Les repasser par `--data` seulement ne suffit pas non plus : l'ancien rendu reste sans base, et les fichiers de la base peuvent tous être en conflit. Un back seul, sans front ni base, n'a rien à faire : ses réponses valent leur défaut. Sinon, avant la première mise à jour, les insérer donc à la main dans le fichier de réponses (malgré son en-tête, c'est le seul cas où le modifier), à la place où Copier les écrit : les clés en `_` restent en tête, puis `auth: none`, `db_port: <port de la base, celui que publie compose.yaml : 127.0.0.1:<port>:5432>` (avec une base seulement) et `has_frontend: <true avec un front, sinon false>` avant `port`, et `postgres: <true avec une base, sinon false>` entre `port` et `project_name`. Puis committer : la fusion est alors juste. Si un conflit apparaît sur le fichier de réponses, garder le côté « after updating ».

## Ce qui est généré

```
backend/
├── <App>.slnx · global.json · Directory.Build.props · Directory.Packages.props · .editorconfig
├── openapi.json                           la spécification OpenAPI, réécrite à chaque build de l'API
├── Dockerfile · .dockerignore             l'image de l'API (voir « Les images »)
├── src/
│   ├── <App>.Api/
│   │   ├── Program.cs                     MarbleStudio.Hosting, puis le groupe /api
│   │   ├── Features/Contact/SendMessage/  une fonctionnalité d'exemple
│   │   │   ├── SendMessageEndpoint.cs     la route, en TypedResults
│   │   │   ├── SendMessageRequest.cs      requête et réponse
│   │   │   ├── SendMessageValidator.cs    FluentValidation
│   │   │   ├── SendMessageHandler.cs      le traitement, qui renvoie un ServiceResult
│   │   │   └── SendMessage.http           requêtes d'exemple, cas d'erreur compris
│   │   ├── Shared/                        ce que plusieurs fonctionnalités partagent
│   │   └── Properties/launchSettings.json environnement Local, port
│   └── <App>.Contracts/                   types partagés avec le front (hubs SignalR) ; vide au départ
└── tests/
    └── <App>.Api.Tests/                   intégration, par fonctionnalité, et test d'architecture
```

### Avec `postgres`

```
backend/
├── compose.yaml                           Postgres local (db) et migrateur commun (migrator)
├── Dockerfile.migrations                  l'image des migrations (voir « Les images »)
├── .config/dotnet-tools.json              dotnet-ef, outil local
├── db/migrations/0001.0.create-contact-message.sql
├── src/
│   ├── <App>.Api/Shared/DatabaseExtensions.cs   contexte EF, contrôle de la base sur /ready
│   └── <App>.Data/Generated/              DbContext et entités, générés par le scaffold
└── tests/<App>.Api.Tests/
    ├── ApiFactory.cs                      l'API sur la base de test
    └── ReadinessTests.cs                  /ready selon la base, /healthz sans elle
```

- **La base locale** est déclarée par `compose.yaml` : Postgres 18 sur `127.0.0.1:<db_port>`, sans mot de passe (elle ne sert qu'au poste), base `<base>` (le nom de l'app, tirets en `_`). Le service `migrator` est l'image publique du migrateur commun de `libs`, à la version figée dans ce fichier. `scripts/db.ps1`, posé par le harness (v0.6.7 et suivantes), s'en sert : `up`, `migrate`, `scaffold`, `update`, `reset`. `scripts/launch.ps1` migre la base avant de lancer l'API.
- **Le schéma est défini en SQL**, dans `db/migrations/NNNN.<issue>.<slug>.sql`. Le code EF de `Data/Generated/` en est le scaffold (`db.ps1 scaffold`), jamais modifié à la main ; ses fichiers sont marqués comme générés (`Generated/.editorconfig`), les analyseurs et `dotnet format` les laissent de côté.
- **La chaîne de connexion** est `ConnectionStrings:Default` : celle du poste dans `appsettings.Local.json` (sans secret), ailleurs la variable `ConnectionStrings__Default`. Sans elle, l'API refuse de démarrer.
- **`/ready` vérifie la base**, avec un délai de 2 secondes, par une connexion qui lui est propre, et répond 503 quand la base est injoignable ou ne répond plus : l'app sort du trafic sans être redémarrée. `/healthz` n'en dépend jamais. Les réponses ne donnent que `Healthy` ou `Unhealthy`, sans cache.
- **L'exemple enregistre le message** dans `contact_message` ; l'entité EF ne sort pas du handler, qui renvoie un `record`.
- **Les tests d'intégration visent la base de test**, `<base>_test`, à recréer avant de les lancer :

```powershell
pwsh -NoProfile -File scripts/db.ps1 reset -Database <base>_test
dotnet test --solution backend/<App>.slnx
```

### Les images

Elles se construisent depuis `backend/` seul, sans le reste du dépôt :

```powershell
docker build --tag <app>-back backend
docker build --file backend/Dockerfile.migrations --tag <app>-migrations backend
```

- **L'API** (`Dockerfile`) tourne sur l'image `aspnet` *chiseled* de .NET 11 : ni shell ni gestionnaire de paquets, utilisateur non-root, port 8080. La variante `extra` garde les cultures et les fuseaux horaires, comme sur le poste. L'image peut démarrer avec un système de fichiers en lecture seule (le test le vérifie) : c'est au déploiement de l'activer.
- **La configuration vient de l'environnement** : `ConnectionStrings__Default` avec `postgres`, `MarbleStudio__Auth__Authority` et `MarbleStudio__Auth__Audience` avec `auth: oidc`.
- **`appsettings.Local.json` n'entre pas dans l'image** (`.dockerignore`) : avec `auth`, l'environnement `Local` connecte un utilisateur fictif, `admin`.
- **Les analyseurs ne tournent pas dans la construction** : leur config vit hors de `backend/`, et les contrôles du projet les ont déjà passés.
- **Les migrations** (`Dockerfile.migrations`, avec `postgres`) : le migrateur commun et les scripts de `db/migrations/`. Le conteneur lit `MIGRATOR_CONNECTION_STRING`, applique les scripts manquants et s'arrête. Sa version du migrateur est celle de `compose.yaml` : les monter ensemble.

### Avec `auth`

```
backend/
├── src/<App>.Api/
│   ├── appsettings.json                   le mode et le nom de l'app, préfixe de ses groupes Authelia
│   ├── appsettings.Local.json             l'utilisateur et l'annuaire fictifs du poste
│   └── Shared/
│       ├── Permissions.cs                 les permissions de l'app, et les rôles qui les accordent
│       └── AuthenticationExtensions.cs    (oidc) l'authentification pendant l'écriture d'openapi.json
└── tests/<App>.Api.Tests/
    ├── ApiFactory.cs                      CreateClientAs("admin") : un client connecté avec ces rôles
    └── AuthenticationTests.cs             mode attendu, 401, 403, /api/me, impersonation en local
```

- **Chaque route exige un utilisateur connecté**, sauf les sondes, OpenAPI et les routes marquées `AllowAnonymous`. L'exemple demande en plus la permission `Contact.Send` (`RequirePermission`) : 403 sans elle.
- **Le code vérifie des permissions, jamais des rôles.** `Shared/Permissions.cs` les déclare et dit quels rôles les accordent : `admin` et `membre` au départ. Un rôle est le groupe Authelia `<nom de l'app>-<rôle>`. Le nom de l'app ne peut donc avoir ni tiret final ni tirets doublés.
- **`GET /api/me`** donne au front l'utilisateur courant, ses rôles et ses permissions. **`GET /api/users`** cherche un utilisateur à impersonner, avec la permission `Users.Impersonate`.
- **Les deux valeurs ne diffèrent que par le mode d'`appsettings.json`** et, pour `oidc`, par `AuthenticationExtensions` et son appel dans `Program.cs` : `ForwardAuth` lit les en-têtes d'Authelia posés par Traefik, `Oidc` vérifie un jeton. Avec `oidc`, l'environnement de l'app donne `MarbleStudio__Auth__Authority` et `MarbleStudio__Auth__Audience` ; sans elles, l'API refuse de démarrer. Par défaut, le jeton d'Authelia est opaque et sans audience : l'API le refuse (401). Il ne porte pas non plus les groupes : l'utilisateur n'aurait aucun rôle (403). Les réglages à donner à Authelia sont dans le README de `template-react` (« Côté Authelia »). Ils ont été vérifiés avec Authelia 4.39 ; l'app entière, elle, n'a pas encore été essayée. Avec `forward-auth`, les en-têtes ne sont sûrs qu'aux conditions décrites dans le README de `MarbleStudio.Hosting` (NetworkPolicy, et middleware sur chaque route).
- **Sur le poste**, aucun Authelia : `appsettings.Local.json` connecte un utilisateur fictif, `dev` (`admin`). L'en-tête `X-Impersonate-User: alice` (`membre`) ou `bob` (sans rôle) montre l'API telle qu'un autre la voit. Hors du poste, l'impersonation répond 501 tant que l'app n'enregistre pas d'annuaire (`IUserDirectory`).
- **Les tests** se connectent par les en-têtes du mode `ForwardAuth`, quel que soit le mode de l'app : un test choisit ses rôles, sans jeton ni Authelia.
- **`auth` se choisit à la création** : `Program.cs` et les `appsettings*.json` ne sont jamais réécrits par une mise à jour. Changer la réponse d'un back existant ne suffit donc pas. Pour passer d'une valeur à l'autre, modifier aussi à la main `MarbleStudio:Auth:Mode` dans `appsettings.json` (`ForwardAuth` ou `Oidc`) et, dans `Program.cs`, l'appel `builder.UseBuildTimeAuthentication()` juste après `AddMarbleStudioDefaults` (à ajouter pour `oidc`, à retirer pour `forward-auth`). Le test `Mode_IsTheOneOfTheAuthAnswer` échoue tant que le mode ne suit pas la réponse : une app restée en `ForwardAuth` sans le middleware de Traefik croirait les en-têtes de n'importe quel client.

La fonctionnalité d'exemple reçoit le message du formulaire de contact de `template-react`, avec les mêmes règles, plus une longueur maximale par champ. Elle montre les trois issues d'une route : le succès (200 et un reçu), l'entrée invalide (400, détail par champ) et le cas prévu (422 : un message qui contient un lien). Un champ absent ou une valeur inconnue (`subject`) est refusé avant le validateur, par la lecture du JSON : 400 aussi, mais sous la clé `$` ou `$.<champ>`, sans le message du validateur. Elle est à remplacer par la première vraie fonctionnalité.

| Commande (dans `backend/`) | Rôle |
|---|---|
| `dotnet build` | Build, avertissements traités en erreurs |
| `dotnet format --verify-no-changes` | Contrôle du format et du style |
| `dotnet test --solution <App>.slnx` | Tests d'intégration et d'architecture (avec `postgres`, après le `reset` de la base de test) |
| `dotnet watch --project src/<App>.Api` | L'API en local (ce que fait `scripts/launch.ps1`) |

En local, OpenAPI est sur `/openapi/v1.json` et Scalar sur `/scalar/` ; `/healthz` et `/ready` répondent dans tous les environnements. Le même document est écrit dans `openapi.json` à chaque build, et se commite avec le code qui le change.

## Choix techniques

- **Minimal APIs en tranches verticales** (ADR 0001 de `services`) : tout ce qui concerne une action est dans un seul dossier, `Features/<Sujet>/<Action>/`. Une fonctionnalité, c'est une action : un agent la lit et la modifie sans parcourir cinq projets.
- **Pas de médiateur** : la route appelle directement la méthode statique `Handle` de sa fonctionnalité. Suivre une requête ne demande aucun détour.
- **`TypedResults` et `ServiceResult`** : le type de retour de la route donne ses codes de réponse à OpenAPI, sans déclaration à la main. Un cas prévu est un `ServiceError`, traduit en Problem Details par `ToResult` ; seul son statut s'annonce par `.ProducesProblem`.
- **`MarbleStudio.Hosting`** : logs JSON, OpenTelemetry, Problem Details, validation, sondes, OpenAPI et Scalar en deux lignes de `Program.cs`. Sa version est fixée dans `Directory.Packages.props`, comme toutes les autres.
- **Validation par FluentValidation sur le groupe `/api`** : `WithFluentValidation()` applique le validateur de chaque argument de route. Une route hors de ce groupe n'est pas validée.
- **Test d'architecture NetArchTest** : le compilateur n'empêche pas une fonctionnalité d'en utiliser une autre, ce test le refuse, même entre deux actions du même sujet. Il vérifie aussi que chaque type de `Features/` est rangé dans un dossier `<Sujet>/<Action>/`, que seuls `Features/` et `Shared/` utilisent `Data`, et que `Contracts` ne dépend ni de `Api` ni de `Data`. Il est obligatoire, et ne s'affaiblit pas.
- **`TimeProvider` injecté** : l'heure se remplace dans un test, au lieu de dépendre de l'horloge.
- **`openapi.json` écrit au build** (`Microsoft.Extensions.ApiDescription.Server`) : le front génère son client depuis ce fichier, sans lancer l'API, et une route modifiée se voit dans le diff de la PR. Le build démarre l'app pour l'écrire, sans servir de requête : l'API reconnaît ce démarrage (assembly d'entrée `GetDocument.Insider`) et n'y exige ni chaîne de connexion (`postgres`), ni émetteur et audience (`auth: oidc`). Le fichier est dans `_skip_if_exists` : le template n'en livre que la version de l'exemple.
- **Tests d'intégration par `WebApplicationFactory`** : l'API entière, en mémoire, sans port ouvert ; ils vérifient aussi que le document OpenAPI annonce chaque code de la route.
- **.NET 11, `.slnx`, versions centralisées, analyseurs du harness** : le socle du module `dotnet`, avec `TreatWarningsAsErrors` et les règles de style évaluées au build. Seule exception, dans `.editorconfig` : CA1716 ne vérifie pas les espaces de noms, car `Shared` (ADR 0001) est un mot réservé de Visual Basic, sans effet pour une app.

## Faire évoluer le template

```powershell
pwsh -NoProfile -File scripts/test.ps1
```

`scripts/test.ps1` génère un projet dans un dossier temporaire, avec les changements non commités, puis lance build, format, tests et l'API elle-même (`/healthz`, OpenAPI, Scalar). Le build doit laisser `openapi.json` identique au fichier livré, avec et sans `postgres`, avec et sans `auth`. Il vérifie aussi que le test d'architecture refuse une action qui en utilise une autre et un type rangé hors d'un dossier `<Sujet>/<Action>/`, sans refuser deux noms au même début (`Contact`, `ContactAdmin`) ; qu'une mise à jour du template ne ramène pas l'exemple qu'une app a remplacé ; qu'un changement du template dans la variante `postgres` arrive par `copier update` sans `--data`, son `db_port` gardé ; et que chaque valeur non implémentée des questions de liaison, comme un port hors limites, est refusée.

Le scénario `auth` refait ces contrôles pour `forward-auth` et `oidc`, lance l'API en utilisateur fictif, et vérifie que les tests générés refusent le mode de l'autre valeur. Le scénario `postgres`, joué sans `auth` puis avec `oidc`, demande Docker et le harness voisin (`../harness`, ou `-Harness`), dont il prend `scripts/db.ps1`. Il génère un projet avec `postgres=true`, le migre par le migrateur commun, recrée la base de test, lance build, format et tests, vérifie que le code EF livré est celui que produit le scaffold, puis lance l'API et attend 200 sur `/ready`. Il supprime ensuite sa base (`docker compose down --volumes`).

Les images sont construites et lancées (Docker) : celle de l'API seule, qui doit répondre sur `/healthz` ; avec `postgres`, celle des migrations sur une base neuve, puis celle de l'API, qui doit répondre sur `/ready`. Le script vérifie que l'API n'y tourne pas en root, démarre en lecture seule, et n'embarque pas `appsettings.Local.json`.
