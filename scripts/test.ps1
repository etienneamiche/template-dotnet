<#
.SYNOPSIS
  Generates a project from this template, then runs its checks.

.DESCRIPTION
  copier copy into a temporary folder (with the uncommitted changes of this repository), then build,
  dotnet format, tests, and a real run of the API in the Local environment: /healthz, the OpenAPI
  document and Scalar must answer. The shipped openapi.json is removed before the build, which must
  write it again, equal byte for byte to the shipped one, in both variants. demo-check is generated with has_frontend=true. Then checks that the architecture test refuses an action that
  uses another one and a type outside of a Subject/Action folder, and accepts names that share a
  prefix; that an update of the template does not bring back the example feature the app removed, and keeps the openapi.json written by the app;
  that the answers linking the back to the front and to its database are recorded, so that a change of
  compose.yaml reaches an app with a database updated without --data; and that each value of these
  questions that is not implemented yet, a port out of range, and an app name that cannot prefix the
  Authentik groups with auth, are refused. The auth scenario runs the same checks with each value of auth, as the
  fictitious user of the Local environment. The postgres scenario, with and without auth, generates a project with postgres=true and runs it against a real
  local Postgres (Docker), through scripts/db.ps1 of the harness: migrations, tests on the test
  database, the shipped EF code equal to the scaffold, and /ready in a real run. The images of the app are
  built and run (Docker): the API alone in demo-check, the migrations then the API with postgres. The dotnet module of the harness gives the generated project its analyzer config.
  MarbleStudio.Hosting comes from nuget.org, at the version the template declares.

.EXAMPLE
  pwsh -NoProfile -File scripts/test.ps1
#>
param(
  [string] $Harness = (Join-Path $PSScriptRoot '../../harness')
)

$ErrorActionPreference = 'Stop'
$template = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$module = Join-Path $Harness "template/.harness/modules/{% if 'dotnet' in modules %}dotnet{% endif %}/analyzers.globalconfig"
if (-not (Test-Path -LiteralPath $module)) { throw "Dotnet module of the harness not found: $module" }

$root = Join-Path ([IO.Path]::GetTempPath()) 'template-dotnet-check'
$project = Join-Path $root 'demo-check'
$backend = Join-Path $project 'backend'
$failed = @()

function Invoke-Step([string] $Name, [scriptblock] $Command) {
  Write-Host "  $Name" -ForegroundColor Cyan
  & $Command
  if ($LASTEXITCODE -ne 0) { throw "$Name failed ($LASTEXITCODE)" }
}

# A free port for the real run, so that a running app does not make the check fail.
function Get-FreePort {
  $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
  $listener.Start()
  try { $listener.LocalEndpoint.Port } finally { $listener.Stop() }
}

# The build writes backend/openapi.json: the shipped file is removed before the build, which must write it
# again, byte for byte (encoding, line endings and final newline included).
function Invoke-BuildWritingOpenApi([string] $Solution) {
  $file = Join-Path (Get-Location).Path 'openapi.json'
  $shipped = [IO.File]::ReadAllBytes($file)
  Remove-Item -LiteralPath $file
  Invoke-Step 'build' { dotnet build $Solution --nologo --verbosity quiet }
  if (-not (Test-Path -LiteralPath $file)) { throw 'the build did not write openapi.json' }
  if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($file)) -cne [Convert]::ToBase64String($shipped)) {
    throw 'the build wrote another openapi.json: copy the document of a generated project to template/openapi.json.jinja'
  }
  Write-Host '    openapi.json written again by the build, equal to the shipped one'
}

# Starts the API as launch.ps1 does (launch profile: Local environment, port of the template), checks
# the given paths, then stops it.
function Test-Run([string] $Api, [string[]] $Paths, [int] $Port, [string] $ProcessName = 'DemoCheck.Api') {
  $log = Join-Path $root 'run.log'
  $process = Start-Process dotnet -ArgumentList 'run', '--no-build', '--project', $Api -PassThru -NoNewWindow `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err"
  try {
    $base = "http://localhost:$Port"
    $deadline = (Get-Date).AddSeconds(60)
    while ($true) {
      try { Invoke-WebRequest "$base/healthz" -TimeoutSec 2 | Out-Null; break } catch {
        if ($process.HasExited -or (Get-Date) -gt $deadline) { throw "the API did not answer on $base/healthz: $(Get-Content $log -Raw)" }
        Start-Sleep -Milliseconds 500
      }
    }
    foreach ($path in $Paths) {
      $response = Invoke-WebRequest "$base$path" -TimeoutSec 5 -SkipHttpErrorCheck
      if ($response.StatusCode -ne 200) { throw "$path answered $($response.StatusCode)" }
      Write-Host "    $path : 200"
    }
  } finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
    # dotnet run starts the app in a child process: stop it too.
    Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Stop-Process -Force
  }
}

# Builds the image of the API from backend/ (current folder), as the CI of the app does, and runs it with no
# privilege and a read-only file system: non-root user, no setting of the workstation inside, and 200 on the path.
function Test-ApiImage([string] $Tag, [string] $Path, [string[]] $RunArguments = @()) {
  Invoke-Step 'image of the API' { docker build --quiet --tag $Tag . | Out-Null }
  # Named, to be removed even when it does not start.
  $container = $Tag -replace ':', '-'
  try {
    $user = docker image inspect --format '{{.Config.User}}' $Tag
    if ($user -notmatch '^[1-9]\d*$') { throw "the image of the API runs as '$user', expected a non-root uid" }
    # A run killed before its cleanup leaves this container behind.
    docker rm --force --volumes $container 2>&1 | Out-Null
    Invoke-Step 'start of the image' {
      docker run --detach --name $container --read-only --cap-drop ALL --publish '127.0.0.1::8080' @RunArguments $Tag | Out-Null
    }
    $content = Join-Path $root 'image-content'
    if (Test-Path $content) { Remove-Item -Recurse -Force $content }
    Invoke-Step 'content of the image' { docker cp --quiet "${container}:/app" $content }
    if (-not (Test-Path (Join-Path $content 'appsettings.json'))) { throw 'appsettings.json is missing from the image' }
    if (Test-Path (Join-Path $content 'appsettings.Local.json')) { throw 'appsettings.Local.json is in the image' }
    $url = "http://$(docker port $container 8080/tcp | Select-Object -First 1)$Path"
    $deadline = (Get-Date).AddSeconds(60)
    while ($true) {
      $response = try { Invoke-WebRequest $url -TimeoutSec 5 -SkipHttpErrorCheck } catch { $null }
      if ($response.StatusCode -eq 200) { break }
      $running = docker inspect --format '{{.State.Running}}' $container
      if ($running -ne 'true' -or (Get-Date) -gt $deadline) {
        throw "the image of the API did not answer 200 on ${Path}: $($response.StatusCode) $(docker logs $container 2>&1 | Out-String)"
      }
      Start-Sleep -Milliseconds 500
    }
    Write-Host "    $Path : 200, as uid $user, read-only"
  } finally {
    docker rm --force --volumes $container 2>&1 | Out-Null
    docker image rm --force $Tag | Out-Null
  }
}

Write-Host '== demo-check' -ForegroundColor Yellow
try {
  if (Test-Path $project) { Remove-Item -Recurse -Force $project }
  New-Item -ItemType Directory -Force (Join-Path $project '.harness/modules/dotnet') | Out-Null
  Copy-Item -LiteralPath $module (Join-Path $project '.harness/modules/dotnet/analyzers.globalconfig')
  Invoke-Step 'git init' { git init --quiet $project }

  $port = Get-FreePort
  Invoke-Step 'copier copy' {
    copier copy --quiet --defaults --vcs-ref HEAD `
      --data 'project_name=demo-check' --data "port=$port" --data 'has_frontend=true' `
      $template $backend
  }
  Push-Location $backend
  try {
    Invoke-BuildWritingOpenApi 'DemoCheck.slnx'
    Invoke-Step 'format' { dotnet format DemoCheck.slnx --verify-no-changes }
    Invoke-Step 'test' { dotnet test --solution DemoCheck.slnx --no-build }
    Write-Host '  run' -ForegroundColor Cyan
    Test-Run -Api 'src/DemoCheck.Api' -Port $port -Paths '/openapi/v1.json', '/scalar/'
    if (Test-Path 'Dockerfile.migrations') { throw 'an app without a database has an image of the migrations' }
    Test-ApiImage -Tag 'demo-check-api:check' -Path '/healthz'

    # The architecture test refuses an action that uses another one, even of the same subject, and
    # accepts subjects and actions whose names share a prefix (Contact and ContactAdmin).
    $cases = @(
      @{ Name = 'refuses an action that uses a sibling action'; Rule = 'Feature_WhenAnyOtherFeature_DoesNotDependOnIt'; Files = @{
          'Contact/ListMessages/ListMessagesHandler.cs' = "using DemoCheck.Api.Features.Contact.SendMessage;`n`nnamespace DemoCheck.Api.Features.Contact.ListMessages;`n`npublic static class ListMessagesHandler`n{`n    public static ContactSubject Handle() => ContactSubject.Idea;`n}"
        } }
      @{ Name = 'refuses a type outside of a Subject/Action folder'; Rule = 'Features_EveryTypeSitsInASubjectAndActionFolder'; Files = @{
          'Contact/ContactHelper.cs' = "namespace DemoCheck.Api.Features.Contact;`n`npublic static class ContactHelper`n{`n    public static int Value() => 1;`n}"
        } }
      @{ Name = 'accepts names that share a prefix'; Rule = $null; Files = @{
          'ContactAdmin/Archive/ArchiveHandler.cs' = "namespace DemoCheck.Api.Features.ContactAdmin.Archive;`n`npublic static class ArchiveHandler`n{`n    public static ArchiveResponse Handle() => new(1);`n}`n`npublic sealed record ArchiveResponse(int Count);"
          'Contact/SendMessageAll/SendMessageAllHandler.cs' = "namespace DemoCheck.Api.Features.Contact.SendMessageAll;`n`npublic static class SendMessageAllHandler`n{`n    public static SendMessageAllResponse Handle() => new(1);`n}`n`npublic sealed record SendMessageAllResponse(int Count);"
        } }
    )
    foreach ($case in $cases) {
      Write-Host "  architecture test $($case.Name)" -ForegroundColor Cyan
      $written = foreach ($file in $case.Files.Keys) {
        $path = Join-Path 'src/DemoCheck.Api/Features' $file
        New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
        Set-Content -LiteralPath $path -Value $case.Files[$file]
        $path
      }
      try {
        $output = dotnet test --solution DemoCheck.slnx 2>&1 | Out-String
        # A refusal must come from the rule of the case, so that a weakened rule cannot hide behind another one.
        $ok = if ($case.Rule) { $LASTEXITCODE -ne 0 -and $output -match [regex]::Escape($case.Rule) } else { $LASTEXITCODE -eq 0 }
        if (-not $ok) {
          throw "architecture test: expected $(if ($case.Rule) { "a refusal by $($case.Rule)" } else { 'no refusal' }): $output"
        }
      } finally {
        $written | ForEach-Object { Remove-Item -LiteralPath $_ }
        Get-ChildItem 'src/DemoCheck.Api/Features' -Directory -Recurse | Sort-Object { $_.FullName.Length } -Descending |
          Where-Object { -not (Get-ChildItem $_.FullName -Force) } | Remove-Item
      }
    }
  } finally {
    Pop-Location
  }
  Write-Host '  ok' -ForegroundColor Green
} catch {
  Write-Host "  $_" -ForegroundColor Red
  $failed += 'demo-check'
}

# The auth option, with each of its values: the same checks as demo-check, then a real run as the fictitious user
# of appsettings.Local.json. The build writes openapi.json without the Authority and the Audience that Oidc requires.
foreach ($auth in 'forward-auth', 'oidc') {
  Write-Host "== auth: $auth" -ForegroundColor Yellow
  # One folder per value: Windows may still hold the executable of the previous run.
  $authProject = Join-Path $root "demo-auth-$auth"
  try {
    if (Test-Path $authProject) { Remove-Item -Recurse -Force $authProject }
    New-Item -ItemType Directory -Force (Join-Path $authProject '.harness/modules/dotnet') | Out-Null
    Copy-Item -LiteralPath $module (Join-Path $authProject '.harness/modules/dotnet/analyzers.globalconfig')
    Invoke-Step 'git init' { git init --quiet $authProject }
    $port = Get-FreePort
    Invoke-Step 'copier copy' {
      copier copy --quiet --defaults --vcs-ref HEAD `
        --data 'project_name=demo-auth' --data "port=$port" --data "auth=$auth" `
        $template (Join-Path $authProject 'backend')
    }
    Push-Location (Join-Path $authProject 'backend')
    try {
      Invoke-BuildWritingOpenApi 'DemoAuth.slnx'
      Invoke-Step 'format' { dotnet format DemoAuth.slnx --verify-no-changes }
      Invoke-Step 'test' { dotnet test --solution DemoAuth.slnx --no-build }
      # An update that changes the auth answer leaves appsettings.json as it is: the generated tests must refuse
      # the mode of the other value.
      Write-Host '  the tests refuse the mode of the other value' -ForegroundColor Cyan
      $settings = Join-Path (Get-Location).Path 'src/DemoAuth.Api/appsettings.json'
      $shippedSettings = [IO.File]::ReadAllText($settings)
      $mode, $other = if ($auth -eq 'oidc') { 'Oidc', 'ForwardAuth' } else { 'ForwardAuth', 'Oidc' }
      if (-not $shippedSettings.Contains("""Mode"": ""$mode""")) { throw "appsettings.json does not have the mode $mode" }
      try {
        [IO.File]::WriteAllText($settings, $shippedSettings.Replace("""Mode"": ""$mode""", """Mode"": ""$other"""))
        $output = dotnet test --solution DemoAuth.slnx --no-build 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0 -or $output -notmatch 'Mode_IsTheOneOfTheAuthAnswer') { throw "the tests accepted the mode $other with auth: $auth" }
      } finally {
        [IO.File]::WriteAllText($settings, $shippedSettings)
      }
      Write-Host '  run' -ForegroundColor Cyan
      Test-Run -Api 'src/DemoAuth.Api' -Port $port -Paths '/api/me', '/api/users', '/openapi/v1.json' -ProcessName 'DemoAuth.Api'
    } finally {
      Pop-Location
    }
    Write-Host '  ok' -ForegroundColor Green
  } catch {
    Write-Host "  $_" -ForegroundColor Red
    $failed += "auth: $auth"
  }
}

# The postgres option, against a real local Postgres (Docker): migrations by the shared migrator through
# scripts/db.ps1 of the harness, integration tests on the test database, the EF code of the template equal
# to what the scaffold generates, and /ready answering on the database in a real run. With and without auth,
# whose tests share the factory of the test database.
foreach ($auth in 'none', 'oidc') {
  Write-Host "== postgres, auth: $auth" -ForegroundColor Yellow
  $pg = Join-Path $root "demo-pg-$auth"
  $pgBackend = Join-Path $pg 'backend'
  $compose = Join-Path $pgBackend 'compose.yaml'
  try {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'docker is required for the postgres scenario (Docker Desktop).' }
    $dbScript = Join-Path $Harness "template/{% if kind in ['app', 'game', 'sandbox', 'libs'] and ('react' in modules or 'dotnet' in modules) %}scripts{% endif %}/{% if kind in ['app', 'game', 'sandbox'] and 'dotnet' in modules %}db.ps1{% endif %}"
    if (-not (Test-Path -LiteralPath $dbScript)) { throw "db.ps1 of the harness not found: $dbScript" }
    if (Test-Path $pg) { Remove-Item -Recurse -Force $pg }
    New-Item -ItemType Directory -Force (Join-Path $pg '.harness/modules/dotnet'), (Join-Path $pg 'scripts') | Out-Null
    Copy-Item -LiteralPath $module (Join-Path $pg '.harness/modules/dotnet/analyzers.globalconfig')
    Copy-Item -LiteralPath $dbScript (Join-Path $pg 'scripts/db.ps1')
    Invoke-Step 'git init' { git init --quiet $pg }

    $port = Get-FreePort
    $dbPort = Get-FreePort
    Invoke-Step 'copier copy' {
      copier copy --quiet --defaults --vcs-ref HEAD `
        --data 'project_name=demo-pg' --data "port=$port" --data 'postgres=true' --data "db_port=$dbPort" --data "auth=$auth" `
        $template $pgBackend
    }
    $db = Join-Path $pg 'scripts/db.ps1'
    Push-Location $pgBackend
    try {
      Invoke-BuildWritingOpenApi 'DemoPg.slnx'
      Invoke-Step 'format' { dotnet format DemoPg.slnx --verify-no-changes }
      Invoke-Step 'db migrate' { pwsh -NoProfile -File $db migrate }
      Invoke-Step 'db reset of the test database' { pwsh -NoProfile -File $db reset -Database demo_pg_test }
      Invoke-Step 'test' { dotnet test --solution DemoPg.slnx --no-build }

      # The EF code shipped by the template is what the scaffold generates from the first migration.
      $generated = 'src/DemoPg.Data/Generated'
      $read = { Get-ChildItem $generated -Filter *.cs | Sort-Object Name | ForEach-Object { $_.Name; (Get-Content $_.FullName -Raw) -replace "`r`n", "`n" } }
      $shipped = (& $read) -join "`n"
      Invoke-Step 'db scaffold' { pwsh -NoProfile -File $db scaffold }
      if (((& $read) -join "`n") -cne $shipped) { throw "the EF code of the template differs from the scaffold of its migrations ($generated)" }
      Write-Host '    Generated/ equals the scaffold'

      Write-Host '  run' -ForegroundColor Cyan
      Test-Run -Api 'src/DemoPg.Api' -Port $port -Paths '/ready', '/openapi/v1.json' -ProcessName 'DemoPg.Api'

      # The images, on a database of their own: the migrations image creates the schema, then the API answers on it.
      $migrator = 'ghcr\.io/etienneamiche/marblestudio-migrator:\S+'
      $versions = foreach ($file in 'compose.yaml', 'Dockerfile.migrations') { (Select-String -LiteralPath $file -Pattern $migrator).Matches.Value }
      if (@($versions).Count -ne 2 -or $versions[0] -cne $versions[1]) { throw "compose.yaml and Dockerfile.migrations use different migrators: $versions" }
      $migrations = 'demo-pg-migrations:check'
      $connection = 'Host=db;Username=postgres;Database=demo_pg_image'
      Invoke-Step 'image of the migrations' { docker build --quiet --file Dockerfile.migrations --tag $migrations . | Out-Null }
      try {
        Invoke-Step 'run the migrations' {
          docker run --rm --network demo-pg_default --env "MIGRATOR_CONNECTION_STRING=$connection" --env 'MIGRATOR_ENSURE_DATABASE=true' $migrations
        }
      } finally {
        docker image rm --force $migrations | Out-Null
      }
      $tables = docker compose exec -T db psql --username postgres --dbname demo_pg_image --tuples-only --no-align --command "select to_regclass('contact_message')"
      if ("$tables".Trim() -cne 'contact_message') { throw 'the image of the migrations did not create contact_message' }
      $arguments = @('--network', 'demo-pg_default', '--env', "ConnectionStrings__Default=$connection")
      if ($auth -eq 'oidc') {
        $arguments += '--env', 'MarbleStudio__Auth__Authority=https://auth.example.invalid/', '--env', 'MarbleStudio__Auth__Audience=demo-pg'
      }
      Test-ApiImage -Tag 'demo-pg-api:check' -Path '/ready' -RunArguments $arguments
    } finally {
      Pop-Location
    }
    Write-Host '  ok' -ForegroundColor Green
  } catch {
    Write-Host "  $_" -ForegroundColor Red
    $failed += "postgres, auth: $auth"
  } finally {
    if ((Test-Path -LiteralPath $compose) -and (Get-Command docker -ErrorAction SilentlyContinue)) {
      docker compose --file $compose --profile '*' down --volumes 2>&1 | Out-Null
    }
  }
}

# An update of the template keeps what the app did: the example feature, once replaced by the app's
# own feature, does not come back, and the openapi.json written by the build of the app stays. The template is committed as is (uncommitted changes included) in
# a temporary clone, as two versions, to update from the first to the second.
Write-Host '== update' -ForegroundColor Yellow
try {
  $clone = Join-Path $root 'template-clone'
  $app = Join-Path $root 'demo-update'
  foreach ($dir in $clone, $app) { if (Test-Path $dir) { Remove-Item -Recurse -Force $dir } }
  $git = @('-c', 'user.name=check', '-c', 'user.email=check@example.invalid', '-c', 'core.hooksPath=', '-c', 'core.autocrlf=false')
  Invoke-Step 'template versions' {
    git clone --quiet $template $clone
    Remove-Item -Recurse -Force (Join-Path $clone 'template')
    Copy-Item -Recurse (Join-Path $template 'template') (Join-Path $clone 'template')
    Copy-Item (Join-Path $template 'copier.yml') (Join-Path $clone 'copier.yml')
    git -C $clone add -- copier.yml template
    git -C $clone @git commit --quiet --allow-empty -m 'check: first version'
    git -C $clone tag v0.0.1
    # The second version changes the example and its OpenAPI document, as a real evolution of the template would.
    Get-ChildItem (Join-Path $clone 'template') -Recurse -File -Filter 'SendMessage*.cs.jinja' |
      ForEach-Object { Add-Content -LiteralPath $_.FullName -Value "`n// Changed by the second version." }
    # And compose.yaml, which only exists with postgres: the update of an app with a database must bring it.
    Add-Content -LiteralPath (Join-Path $clone 'template/{% if postgres %}compose.yaml{% endif %}.jinja') -Value '# Changed by the second version.'
    $document = Join-Path $clone 'template/openapi.json.jinja'
    Set-Content -LiteralPath $document -Value ((Get-Content -LiteralPath $document -Raw) -replace '"version": "1.0.0"', '"version": "2.0.0"') -NoNewline
    git -C $clone @git commit --quiet --all -m 'check: second version'
    git -C $clone tag v0.0.2
  }
  New-Item -ItemType Directory -Force (Join-Path $app '.harness/modules/dotnet') | Out-Null
  Copy-Item -LiteralPath $module (Join-Path $app '.harness/modules/dotnet/analyzers.globalconfig')
  Invoke-Step 'git init' { git init --quiet $app }
  Invoke-Step 'copier copy v0.0.1' {
    copier copy --quiet --defaults --vcs-ref v0.0.1 --data 'project_name=demo-update' $clone (Join-Path $app 'backend')
  }
  Push-Location (Join-Path $app 'backend')
  try {
    # The app replaces the example by its own feature.
    Remove-Item -Recurse -Force 'src/DemoUpdate.Api/Features/Contact', 'tests/DemoUpdate.Api.Tests/Features/Contact'
    $program = 'src/DemoUpdate.Api/Program.cs'
    (Get-Content -LiteralPath $program) | Where-Object { $_ -notmatch 'SendMessage' } | Set-Content -LiteralPath $program
    New-Item -ItemType Directory -Force 'src/DemoUpdate.Api/Features/Notes/AddNote' | Out-Null
    Set-Content -LiteralPath 'src/DemoUpdate.Api/Features/Notes/AddNote/AddNoteHandler.cs' -Value "namespace DemoUpdate.Api.Features.Notes.AddNote;`n`npublic static class AddNoteHandler`n{`n    public static int Handle() => 1;`n}"
    # The build of the app writes its own document, without the example route: the update must keep it.
    Invoke-Step 'build of the app' { dotnet build DemoUpdate.slnx --nologo --verbosity quiet }
    $document = [IO.File]::ReadAllText((Join-Path (Get-Location).Path 'openapi.json'))
    if ($document.Contains('/api/contact/messages')) { throw 'the build of the app did not rewrite openapi.json' }
    Invoke-Step 'commit the app' { git -C $app -c core.autocrlf=false add -- .harness backend ; git -C $app @git commit --quiet -m 'app' }
    Invoke-Step 'copier update v0.0.2' {
      copier update --quiet --defaults --vcs-ref v0.0.2 --answers-file .copier-answers.dotnet.yml
    }
    if (Test-Path 'src/DemoUpdate.Api/Features/Contact') { throw 'the update brought the example feature back' }
    if (Test-Path 'tests/DemoUpdate.Api.Tests/Features/Contact') { throw 'the update brought the example tests back' }
    if (-not (Select-String -LiteralPath '.copier-answers.dotnet.yml' -Pattern '_commit: v0.0.2' -Quiet)) { throw 'the update did not reach v0.0.2' }
    if ([IO.File]::ReadAllText((Join-Path (Get-Location).Path 'openapi.json')) -cne $document) { throw 'the update replaced the openapi.json of the app' }
    Invoke-Step 'build' { dotnet build DemoUpdate.slnx --nologo --verbosity quiet }
    Invoke-Step 'test' { dotnet test --solution DemoUpdate.slnx --no-build }
  } finally {
    Pop-Location
  }
  # The answers linking the back to the front and to its database are recorded, not hidden: copier update
  # renders the old and the new version of its merge with them, so the change of compose.yaml reaches
  # an app with a database updated without --data.
  $pgApp = Join-Path $root 'demo-update-pg'
  if (Test-Path $pgApp) { Remove-Item -Recurse -Force $pgApp }
  Invoke-Step 'git init (app with a database)' { git init --quiet $pgApp }
  Invoke-Step 'copier copy v0.0.1 with postgres' {
    copier copy --quiet --defaults --vcs-ref v0.0.1 --data 'project_name=demo-update-pg' `
      --data 'has_frontend=true' --data 'postgres=true' --data 'db_port=5299' $clone (Join-Path $pgApp 'backend')
  }
  $pgBackend = Join-Path $pgApp 'backend'
  $answers = Get-Content -LiteralPath (Join-Path $pgBackend '.copier-answers.dotnet.yml') -Raw
  foreach ($answer in 'has_frontend: true', 'postgres: true', 'db_port: 5299', 'auth: none') {
    if (-not $answers.Contains($answer)) { throw "the answers file does not record $answer" }
  }
  Invoke-Step 'commit the app with a database' { git -C $pgApp -c core.autocrlf=false add -- backend ; git -C $pgApp @git commit --quiet -m 'app' }
  Invoke-Step 'copier update v0.0.2 without --data' {
    Push-Location $pgBackend
    try { copier update --quiet --defaults --conflict inline --vcs-ref v0.0.2 --answers-file .copier-answers.dotnet.yml }
    finally { Pop-Location }
  }
  $compose = Get-Content -LiteralPath (Join-Path $pgBackend 'compose.yaml') -Raw
  if ($compose.Contains('<<<<<<<')) { throw 'the update marked a conflict in compose.yaml' }
  if (-not $compose.Contains('# Changed by the second version.')) { throw 'the change of compose.yaml did not reach the app: are the answers still hidden?' }
  if (-not $compose.Contains('127.0.0.1:5299:5432')) { throw 'the update lost the port of the database' }
  Write-Host '    the change of compose.yaml reached the app with a database, port kept'
  Write-Host '  ok' -ForegroundColor Green
} catch {
  Write-Host "  $_" -ForegroundColor Red
  $failed += 'update'
}
# Each value the template does not implement yet is refused, instead of a half-generated project; so are
# a port out of range, and an app name too long for the name of its test database.
Write-Host '== refused values' -ForegroundColor Yellow
$refused = @(
  @{ Data = @('auth=google'); Reason = 'Invalid choice' }
  @{ Data = @('auth=oidc', 'project_name=demo--check'); Reason = 'ni tiret final' }
  @{ Data = @('port=80'); Reason = 'entre 1024 et 65535' }
  @{ Data = @('postgres=true', 'db_port=80'); Reason = 'port de base entre 1024 et 65535' }
  @{ Data = @('postgres=true', "project_name=a$('b' * 58)"); Reason = "le nom de l'app fait 58" }
)
foreach ($case in $refused) {
  $target = Join-Path $root 'refused'
  if (Test-Path $target) { Remove-Item -Recurse -Force $target }
  $data = $case.Data | ForEach-Object { '--data'; $_ }
  $output = copier copy --quiet --defaults --vcs-ref HEAD @data $template $target 2>&1 | Out-String
  $name = $case.Data -join ' '
  # Refused by its validator, not by another failure: the messages say what is not implemented.
  if ($LASTEXITCODE -ne 0 -and $output.Contains($case.Reason)) {
    Write-Host "  $name refused" -ForegroundColor Cyan
  } else {
    Write-Host "  $name was not refused by its validator: $output" -ForegroundColor Red
    $failed += $name
  }
}

if ($failed.Count -gt 0) {
  Write-Host "Failed: $($failed -join ', ')" -ForegroundColor Red
  exit 1
}
Write-Host "All checks pass, in $root" -ForegroundColor Green
