# template-dotnet

Template [Copier](https://copier.readthedocs.io/) du back .NET de l'écosystème `services`. Il génère dans `backend/` une API qui démarre, passe ses contrôles et suit l'ADR 0001 de `services` : minimal APIs, organisées en tranches verticales.

## Générer un back

Depuis la racine d'un projet qui a reçu le harness avec le module `dotnet` :

```powershell
copier copy <chemin-ou-url-de-template-dotnet> backend
pwsh -NoProfile -File scripts/launch.ps1
```

`scripts/launch.ps1`, posé par le harness, lance l'unique projet `backend/src/*.Api` en `dotnet watch`, dans l'environnement `Local`. Le back lit la config d'analyse du harness dans `../.harness/modules/dotnet/analyzers.globalconfig` : il vit dans le `backend/` d'un projet harnessé, pas seul.

Plus tard, `copier update` dans `backend/` reporte les évolutions du template. Les fichiers propres à l'app ne sont jamais écrasés : `Program.cs`, les `appsettings*.json`, `Features/` et `Shared/` de l'API, et `Features/` des tests.

## Options

| Question | Valeurs | Effet |
|---|---|---|
| `project_name` | minuscules, chiffres, tirets | Préfixe des projets et des espaces de noms, en PascalCase (`facture-pro` → `FacturePro.Api`). Par défaut, le dossier parent |
| `port` | entier | Port de l'API en local, dans `launchSettings.json` et les fichiers `.http` (5080 par défaut) |

Les questions cachées `has_frontend`, `postgres` et `auth` relient les briques entre elles ; elles sont passées par `--data`. Seules `has_frontend: false`, `postgres: false` et `auth: none` existent pour l'instant : une autre valeur est refusée. Copier ne les mémorise pas : `copier update` les reprend de `--data`, sinon de leur valeur par défaut.

## Ce qui est généré

```
backend/
├── <App>.slnx · global.json · Directory.Build.props · Directory.Packages.props · .editorconfig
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

La fonctionnalité d'exemple reçoit le message du formulaire de contact de `template-react`, avec les mêmes règles. Elle montre les trois issues d'une route : le succès (200 et un reçu), l'entrée invalide (400, détail par champ) et le cas prévu (422 : un message qui contient un lien). Elle est à remplacer par la première vraie fonctionnalité.

| Commande (dans `backend/`) | Rôle |
|---|---|
| `dotnet build` | Build, avertissements traités en erreurs |
| `dotnet format --verify-no-changes` | Contrôle du format et du style |
| `dotnet test --solution <App>.slnx` | Tests d'intégration et d'architecture |
| `dotnet watch --project src/<App>.Api` | L'API en local (ce que fait `scripts/launch.ps1`) |

En local, OpenAPI est sur `/openapi/v1.json` et Scalar sur `/scalar/` ; `/healthz` et `/ready` répondent dans tous les environnements.

## Choix techniques

- **Minimal APIs en tranches verticales** (ADR 0001 de `services`) : tout ce qui concerne une action est dans un seul dossier, `Features/<Sujet>/<Action>/`. Un agent lit et modifie une fonctionnalité sans parcourir cinq projets.
- **Pas de médiateur** : la route appelle directement la méthode statique `Handle` de sa fonctionnalité. Suivre une requête ne demande aucun détour.
- **`TypedResults` et `ServiceResult`** : le type de retour de la route donne ses codes de réponse à OpenAPI, sans déclaration à la main. Un cas prévu est un `ServiceError`, traduit en Problem Details par `ToResult` ; seul son statut s'annonce par `.ProducesProblem`.
- **`MarbleStudio.Hosting`** : logs JSON, OpenTelemetry, Problem Details, validation, sondes, OpenAPI et Scalar en deux lignes de `Program.cs`. Sa version est fixée dans `Directory.Packages.props`, comme toutes les autres.
- **Validation par FluentValidation sur le groupe `/api`** : `WithFluentValidation()` applique le validateur de chaque argument de route. Une route hors de ce groupe n'est pas validée.
- **Test d'architecture NetArchTest** : le compilateur n'empêche pas une fonctionnalité d'en utiliser une autre, ce test le refuse. Il vérifie aussi que seuls `Features/` et `Shared/` utilisent `Data`, et que `Contracts` ne dépend de rien. Il est obligatoire, et ne s'affaiblit pas.
- **`TimeProvider` injecté** : l'heure se remplace dans un test, au lieu de dépendre de l'horloge.
- **Tests d'intégration par `WebApplicationFactory`** : l'API entière, en mémoire, sans port ouvert ; ils vérifient aussi que le document OpenAPI annonce chaque code de la route.
- **.NET 11, `.slnx`, versions centralisées, analyseurs du harness** : le socle du module `dotnet`, avec `TreatWarningsAsErrors` et les règles de style évaluées au build.

## Faire évoluer le template

```powershell
pwsh -NoProfile -File scripts/test.ps1
```

`scripts/test.ps1` génère un projet dans un dossier temporaire, avec les changements non commités, puis lance build, format, tests et l'API elle-même (`/healthz`, OpenAPI, Scalar). Il vérifie aussi que le test d'architecture refuse une fonctionnalité qui en utilise une autre, et que chaque valeur non implémentée des questions cachées est refusée.
