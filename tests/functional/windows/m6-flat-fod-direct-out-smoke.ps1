param(
  [string]$NixBinDir = 'nix-current\bin'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location -Path $PSScriptRoot

function Assert-ElevatedAdmin {
  $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'This smoke must run from an elevated (Administrator) PowerShell session.'
  }
}

function Resolve-DaemonExe {
  param([Parameter(Mandatory = $true)][string]$BinDir)

  $candidates = @(
    (Join-Path $BinDir 'nix-daemon-windows.exe'),
    (Join-Path $BinDir 'nix-daemon.exe')
  )
  $resolved = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
  if (-not $resolved) {
    throw "Could not find daemon binary. Checked: $($candidates -join ', ')"
  }
  return $resolved
}

function Invoke-CapturedCommand {
  param(
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][string]$FilePath,
    [Parameter(Mandatory = $true)][string[]]$ArgumentList
  )

  Write-Host "=== $Label ==="
  Write-Host ("CMD: {0} {1}" -f $FilePath, ($ArgumentList -join ' '))

  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $output = & $FilePath @ArgumentList 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $old
  }

  Write-Host "EXIT=$exitCode"
  Write-Host $output
  if ($exitCode -ne 0) {
    throw "$Label failed with exit code $exitCode"
  }
  return $output
}

function Get-BuildOutputPath {
  param([Parameter(Mandatory = $true)][string]$OutputText)

  $lines = ($OutputText -split "`r?`n") | Where-Object { $_.Trim().Length -gt 0 }
  $reversed = @($lines)
  [array]::Reverse($reversed)
  foreach ($line in $reversed) {
    $trim = $line.Trim()
    if ($trim -match '^[A-Za-z]:\\' -or $trim -match '^/[^ ]+') {
      return $trim
    }
  }
  throw 'Could not find build output path in nix-build output'
}

function Resolve-StorePathForHostAccess {
  param([Parameter(Mandatory = $true)][string]$StorePath)

  if ($StorePath -match '^/nix/store/') {
    return ($StorePath -replace '^/nix/store', 'C:\ProgramData\nix\store').Replace('/', '\')
  }
  return $StorePath
}

function Assert-OutputContent {
  param(
    [Parameter(Mandatory = $true)][string]$BuildOutput,
    [Parameter(Mandatory = $true)][string]$ExpectedPattern
  )

  $logicalPath = Get-BuildOutputPath -OutputText $BuildOutput
  if ($logicalPath -notlike '/nix/store/*') {
    throw "Expected logical /nix/store path, got: $logicalPath"
  }

  $hostPath = Resolve-StorePathForHostAccess -StorePath $logicalPath
  if (-not (Test-Path -LiteralPath $hostPath -PathType Leaf)) {
    throw "Output file not found: $logicalPath => $hostPath"
  }

  $content = Get-Content -LiteralPath $hostPath -Raw
  if ($content -notmatch $ExpectedPattern) {
    throw "Unexpected output content: $content"
  }
}

Assert-ElevatedAdmin

if (-not (Test-Path $NixBinDir)) {
  throw "Nix bin path not found: $NixBinDir"
}

$daemonExe = Resolve-DaemonExe -BinDir $NixBinDir
$nixBuildExe = Join-Path $NixBinDir 'nix-build.exe'
if (-not (Test-Path $nixBuildExe)) {
  throw "nix-build.exe not found at $nixBuildExe"
}

$runId = '{0}-{1}' -f ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$controlExprPath = Join-Path $PSScriptRoot "m6-flat-fod-control-$runId.nix"
$flatFodExprPath = Join-Path $PSScriptRoot "m6-flat-fod-direct-out-$runId.nix"
$serviceInstalled = $false
$serviceRemoved = $false

$controlExpr = @'
builtins.derivation {
  name = "m6-flat-fod-control-__RUN_ID__";
  system = builtins.currentSystem;
  __noChroot = true;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows";
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [
    "/D"
    "/Q"
    "/V:ON"
    "/C"
    "set \"payload=%TEMP%\\m6-flat-fod-payload-__RUN_ID__.txt\" && echo flat-fod-direct-out-ok>\"!payload!\" && set \"url=file:///!payload:\\=/!\" && C:\\Windows\\System32\\curl.exe -fL \"!url!\" -o \"%out%\""
  ];
}
'@

$flatFodExpr = @'
builtins.derivation {
  name = "m6-flat-fod-direct-out-__RUN_ID__";
  system = builtins.currentSystem;
  __noChroot = true;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows";
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [
    "/D"
    "/Q"
    "/V:ON"
    "/C"
    "set \"payload=%TEMP%\\m6-flat-fod-payload-__RUN_ID__.txt\" && echo flat-fod-direct-out-ok>\"!payload!\" && set \"url=file:///!payload:\\=/!\" && C:\\Windows\\System32\\curl.exe -fL \"!url!\" -o \"%out%\""
  ];
  outputHashAlgo = "sha256";
  outputHashMode = "flat";
  outputHash = "ef65c4c6730566e864a68720d73d1f4a6eada8c7e45ccf2a63f1f6d1f25253c1";
}
'@

$controlExpr = $controlExpr -replace '__RUN_ID__', $runId
$flatFodExpr = $flatFodExpr -replace '__RUN_ID__', $runId
Set-Content -LiteralPath $controlExprPath -Value $controlExpr -Encoding Ascii
Set-Content -LiteralPath $flatFodExprPath -Value $flatFodExpr -Encoding Ascii

try {
  Invoke-CapturedCommand -Label '1) Uninstall cleanup (idempotent preflight)' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null

  Invoke-CapturedCommand -Label '2) Install service (dev mode)' -FilePath $daemonExe -ArgumentList @('--install-service', '--dev-mode') | Out-Null
  $serviceInstalled = $true

  $oldRemote = $env:NIX_REMOTE
  try {
    $env:NIX_REMOTE = 'daemon'

    $controlOutput = Invoke-CapturedCommand -Label '3) Build non-fixed curl -o %out% through daemon' -FilePath $nixBuildExe -ArgumentList @(
      '--extra-experimental-features', 'windows-builder',
      '--no-out-link',
      $controlExprPath
    )
    Assert-OutputContent -BuildOutput $controlOutput -ExpectedPattern 'flat-fod-direct-out-ok'
    Write-Host 'ASSERT: non-fixed curl -o %out% succeeds'

    $flatFodOutput = Invoke-CapturedCommand -Label '4) Build flat fixed-output curl -o %out% through daemon' -FilePath $nixBuildExe -ArgumentList @(
      '--extra-experimental-features', 'windows-builder',
      '--no-out-link',
      $flatFodExprPath
    )
    Assert-OutputContent -BuildOutput $flatFodOutput -ExpectedPattern 'flat-fod-direct-out-ok'
    Write-Host 'ASSERT: flat fixed-output curl -o %out% succeeds'
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  Invoke-CapturedCommand -Label '5) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
  $serviceInstalled = $false
  $serviceRemoved = $true

  Write-Host 'M6 flat fixed-output direct out smoke passed.'
}
finally {
  Remove-Item -LiteralPath $controlExprPath -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $flatFodExprPath -Force -ErrorAction SilentlyContinue

  if ($serviceInstalled -and -not $serviceRemoved) {
    try {
      Invoke-CapturedCommand -Label 'Finalizer: uninstall service after failure' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null
      Write-Host 'Finalizer: attempted service uninstall after failure path.'
    }
    catch {
      Write-Host "Finalizer warning: service uninstall failed: $($_.Exception.Message)"
    }
  }
}
