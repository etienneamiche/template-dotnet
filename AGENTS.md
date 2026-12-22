# template-dotnet

Template Copier du back .NET (minimal APIs, tranches verticales)

## Spécificités de ce projet

- **Le code de ce dépôt est un template** : `template/` est copié par Copier (`copier.yml`, suffixe `.jinja` pour les fichiers à variables). Ses fichiers suivent les conventions du module `dotnet` et l'ADR 0001 de `services` comme s'ils vivaient dans `backend/`. Les noms de dossiers `{{ namespace }}.*` deviennent le préfixe de l'app.
- **Les contrôles de fin de tour ne voient pas le projet généré** : après une modification, lancer `pwsh -NoProfile -File scripts/test.ps1`. Il génère un projet avec les changements non commités, et y lance build, format, tests et l'API.
- **Un fichier corrigé dans un projet généré revient dans `template/` à la main** : presque tous sont en `.jinja` (espace de noms). Dans un `.http`, les variables du fichier s'écrivent `{% raw %}{{host}}{% endraw %}`.
- **`_skip_if_exists` ne garde que les fichiers que l'app modifie toujours** (`Program.cs`, `appsettings*.json`, et `openapi.json`, réécrit par son build) : `copier update` ne les écrase pas. La fonctionnalité d'exemple n'y est pas : l'app la remplace, et la fusion de Copier respecte sa suppression (scénario de mise à jour de `scripts/test.ps1`).
- **L'exemple ne gagne pas de fichier, et son point d'entrée ne change pas** : une suppression n'est respectée que pour les fichiers déjà livrés. Un fichier ajouté à `Features/Contact/` par une version suivante apparaîtrait seul dans une app qui a supprimé l'exemple, et casserait son build. Et `Program.cs`, figé dans l'app, appelle toujours `MapSendMessage`. Une évolution de cette ampleur passe par une nouvelle fonctionnalité d'exemple, ou une note de mise à jour.
- **Le test d'architecture ne s'affaiblit pas** : une fonctionnalité, c'est une action (`Features/<Sujet>/<Action>/`). Une règle de `ArchitectureTests` qui gêne signale un code à déplacer dans `Shared/`, pas une règle à retirer. NetArchTest compare les espaces de noms segment par segment : `Contact` n'englobe pas `ContactAdmin`.
- **Le code EF de `Data/Generated/` est le scaffold de `db/migrations/`** (option `postgres`) : une migration ajoutée ou modifiée dans le template s'accompagne du code régénéré, recopié depuis un projet généré. Le scénario `postgres` de `scripts/test.ps1` (Docker requis) refuse tout écart.
- **`template/openapi.json.jinja` est le document qu'écrit le build d'un projet généré** (le titre est une variable, les routes d'utilisateur et leurs codes dépendent d'`auth`, sans saut de ligne final). Une route de l'exemple qui change s'accompagne de ce fichier, recopié depuis un projet généré : `scripts/test.ps1` refuse tout écart, avec et sans `postgres`, avec et sans `auth`.
- **Les images se construisent depuis `backend/` seul** : rien dans un `Dockerfile` ne dépend du reste du dépôt de l'app. `appsettings.Local.json` (utilisateur fictif `admin` avec `auth`) n'entre jamais dans une image : `.dockerignore` l'écarte. `Dockerfile.migrations` et `compose.yaml` figent la même version du migrateur commun. `scripts/test.ps1` vérifie les trois.
- **`MarbleStudio.Hosting` vient de nuget.org**, à la version de `template/Directory.Packages.props.jinja`. Une évolution dont le template a besoin se publie d'abord depuis `libs`.
- **`auth` ne change rien quand il vaut `none`** : tout ce qu'il ajoute est sous condition, y compris dans l'exemple. `forward-auth` et `oidc` ne diffèrent que par le mode d'`appsettings.json` et par `AuthenticationExtensions` (`oidc`) : le code d'authentification vit dans `MarbleStudio.Hosting`, pas ici.
- **Questions de liaison** (`has_frontend`, `postgres`, `db_port`, `auth`) : chaque valeur non implémentée est refusée par son `validator`. Implémenter une valeur, c'est lever ce refus dans la même PR, et l'ôter de la liste des valeurs refusées de `scripts/test.ps1`. **Elles restent enregistrées, jamais `when: false`** : Copier cache une telle question même passée par `--data`, et rend alors l'ancienne et la nouvelle version de sa fusion avec sa valeur par défaut. Une mise à jour perdrait des changements sans signal, et `update-project.ps1` de `services` refuse ces projets. Seul un `when` qui dépend d'une réponse enregistrée est sans risque (`db_port` avec `postgres`). `namespace` et `db_name`, dérivées de `project_name`, restent cachées. Le scénario `update` de `scripts/test.ps1` le vérifie.

## Conventions communes

Ce fichier appartient au projet. Les règles communes à tous les projets sont importées ci-dessous et gérées par le harness : ne pas les recopier ici.

@.harness/conventions/core.md
