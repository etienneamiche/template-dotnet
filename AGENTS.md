# template-dotnet

Template Copier du back .NET (minimal APIs, tranches verticales)

## Spécificités de ce projet

- **Le code de ce dépôt est un template** : `template/` est copié par Copier (`copier.yml`, suffixe `.jinja` pour les fichiers à variables). Ses fichiers suivent les conventions du module `dotnet` et l'ADR 0001 de `services` comme s'ils vivaient dans `backend/`. Les noms de dossiers `{{ namespace }}.*` deviennent le préfixe de l'app.
- **Les contrôles de fin de tour ne voient pas le projet généré** : après une modification, lancer `pwsh -NoProfile -File scripts/test.ps1`. Il génère un projet avec les changements non commités, et y lance build, format, tests et l'API.
- **Un fichier corrigé dans un projet généré revient dans `template/` à la main** : presque tous sont en `.jinja` (espace de noms). Dans un `.http`, les variables du fichier s'écrivent `{% raw %}{{host}}{% endraw %}`.
- **Les fichiers propres à l'app** (`Program.cs`, `appsettings*.json`, `Features/` et `Shared/` de l'API, `Features/` des tests) sont dans `_skip_if_exists` : `copier update` ne les écrase pas. Un fichier ajouté à cette famille rejoint la liste.
- **Le test d'architecture ne s'affaiblit pas** : une règle de `ArchitectureTests` qui gêne signale un code à déplacer dans `Shared/`, pas une règle à retirer.
- **`MarbleStudio.Hosting` vient de nuget.org**, à la version de `template/Directory.Packages.props`. Une évolution dont le template a besoin se publie d'abord depuis `libs`.
- **Questions cachées** (`has_frontend`, `postgres`, `auth`) : chaque valeur non implémentée est refusée par son `validator`. Implémenter une valeur, c'est lever ce refus dans la même PR, et l'ôter de la liste des valeurs refusées de `scripts/test.ps1`. Avec `when: false`, Copier ne mémorise pas ces réponses : `services` doit les repasser à chaque mise à jour dès qu'une autre valeur existe.

## Conventions communes

Ce fichier appartient au projet. Les règles communes à tous les projets sont importées ci-dessous et gérées par le harness : ne pas les recopier ici.

@.harness/agents/core.md
