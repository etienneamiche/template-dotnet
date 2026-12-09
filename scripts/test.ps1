<#
.SYNOPSIS
  Generates a project from this template, then runs its checks.

.DESCRIPTION
  copier copy into a temporary folder (with the uncommitted changes of this repository), then build,
  dotnet format, tests, and a real run of the API in the Local environment: /healthz, the OpenAPI
  document and Scalar must answer. Then checks that the architecture test refuses a feature that
  uses another one, and that each value of a hidden question that is not implemented yet is
  refused. The dotnet module of the harness gives the generated project its analyzer config.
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

# Starts the API as launch.ps1 does (launch profile: Local environment, port of the template), checks
# the given paths, then stops it.
function Test-Run([string] $Api, [string[]] $Paths, [int] $Port) {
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
    Get-Process -Name 'DemoCheck.Api' -ErrorAction SilentlyContinue | Stop-Process -Force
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
      --data 'project_name=demo-check' --data "port=$port" `
      $template $backend
  }
  Push-Location $backend
  try {
    Invoke-Step 'build' { dotnet build DemoCheck.slnx --nologo --verbosity quiet }
    Invoke-Step 'format' { dotnet format DemoCheck.slnx --verify-no-changes }
    Invoke-Step 'test' { dotnet test --solution DemoCheck.slnx --no-build }
    Write-Host '  run' -ForegroundColor Cyan
    Test-Run -Api 'src/DemoCheck.Api' -Port $port -Paths '/openapi/v1.json', '/scalar/'

    # The architecture test must refuse a feature that uses the inside of another one.
    $leak = 'src/DemoCheck.Api/Features/Leak/UseContact/UseContactHandler.cs'
    New-Item -ItemType Directory -Force (Split-Path $leak) | Out-Null
    Set-Content -LiteralPath $leak -Value @'
using DemoCheck.Api.Features.Contact.SendMessage;

namespace DemoCheck.Api.Features.Leak.UseContact;

public static class UseContactHandler
{
    public static ContactSubject Handle() => ContactSubject.Idea;
}
'@
    try {
      Write-Host '  architecture test refuses a dependency between features' -ForegroundColor Cyan
      $output = dotnet test --solution DemoCheck.slnx 2>&1 | Out-String
      if ($LASTEXITCODE -eq 0 -or $output -notmatch 'Feature_WhenAnyOtherFeature_DoesNotDependOnIt') {
        throw "the architecture test did not refuse Features/Leak: $output"
      }
    } finally {
      Remove-Item -Recurse -Force 'src/DemoCheck.Api/Features/Leak'
    }
  } finally {
    Pop-Location
  }
  Write-Host '  ok' -ForegroundColor Green
} catch {
  Write-Host "  $_" -ForegroundColor Red
  $failed += 'demo-check'
}

# Each value the template does not implement yet is refused, instead of a half-generated project.
Write-Host '== refused values' -ForegroundColor Yellow
foreach ($value in 'has_frontend=true', 'postgres=true', 'auth=oidc') {
  $target = Join-Path $root 'refused'
  if (Test-Path $target) { Remove-Item -Recurse -Force $target }
  $output = copier copy --quiet --defaults --vcs-ref HEAD --data $value $template $target 2>&1 | Out-String
  # Refused by its validator, not by another failure: the messages say what is not implemented.
  if ($LASTEXITCODE -ne 0 -and $output -match 'Seul (postgres|auth)|front arrive') {
    Write-Host "  $value refused" -ForegroundColor Cyan
  } else {
    Write-Host "  $value was not refused by its validator: $output" -ForegroundColor Red
    $failed += $value
  }
}

if ($failed.Count -gt 0) {
  Write-Host "Failed: $($failed -join ', ')" -ForegroundColor Red
  exit 1
}
Write-Host "All checks pass, in $root" -ForegroundColor Green
