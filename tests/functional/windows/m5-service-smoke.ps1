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

function Get-ServiceSnapshot {
  $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='nix-daemon'" -ErrorAction SilentlyContinue
  if (-not $service) {
    return $null
  }
  return $service
}

function Assert-ServiceInstalled {
  $service = Get-ServiceSnapshot
  if (-not $service) {
    throw "Service nix-daemon was not found"
  }
  if ($service.State -ne 'Running') {
    throw "Expected nix-daemon service State=Running, got: $($service.State)"
  }
  if ($service.StartMode -ne 'Auto') {
    throw "Expected nix-daemon StartMode=Auto, got: $($service.StartMode)"
  }
  if ($service.StartName -ne 'LocalSystem') {
    throw "Expected nix-daemon StartName=LocalSystem, got: $($service.StartName)"
  }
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
  throw "Could not find build output path in nix-build output"
}

function Resolve-StorePathForHostAccess {
  param([Parameter(Mandatory = $true)][string]$StorePath)

  if ($StorePath -match '^/nix/store/') {
    return ($StorePath -replace '^/nix/store', 'C:\ProgramData\nix\store').Replace('/', '\')
  }
  return $StorePath
}

function Test-LocalUserAbsent {
  param([Parameter(Mandatory = $true)][string]$Name)

  try {
    $user = Get-LocalUser -Name $Name -ErrorAction Stop
    return $false
  }
  catch {
    return $true
  }
}

function Test-FirewallRulePresent {
  param([Parameter(Mandatory = $true)][string]$RuleName)

  try {
    $rule = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction Stop
    return $null -ne $rule
  }
  catch {
    return $false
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

$runId = "{0}-{1}" -f ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$exprPath = Join-Path $PSScriptRoot "m5-service-smoke-$runId.nix"

try {
  Invoke-CapturedCommand -Label '1) Uninstall cleanup (idempotent preflight)' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null

  Invoke-CapturedCommand -Label '2) Install service' -FilePath $daemonExe -ArgumentList @('--install-service') | Out-Null
  Assert-ServiceInstalled
  Write-Host "ASSERT: service exists, running, auto-start, LocalSystem"

  $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'NOTE: current account belongs to Administrators; using closest available client token in this session.'
  }

  $expr = @'
derivation {
  name = "m5-service-smoke-__RUN_ID__";
  system = builtins.currentSystem;
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "echo hi>%out%" ];
}
'@
  $expr = $expr -replace '__RUN_ID__', $runId
  Set-Content -LiteralPath $exprPath -Value $expr -Encoding Ascii

  $oldRemote = $env:NIX_REMOTE
  try {
    $env:NIX_REMOTE = 'daemon'
    $buildOutput = Invoke-CapturedCommand -Label '3) Build through daemon client path' -FilePath $nixBuildExe -ArgumentList @(
      '--extra-experimental-features', 'windows-builder',
      '--no-out-link',
      $exprPath
    )
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }

  $logicalPath = Get-BuildOutputPath -OutputText $buildOutput
  if ($logicalPath -notlike '/nix/store/*') {
    throw "Expected logical /nix/store path from daemon build, got: $logicalPath"
  }
  $hostPath = Resolve-StorePathForHostAccess -StorePath $logicalPath
  if (-not (Test-Path $hostPath)) {
    throw "Could not resolve output path from build output: $logicalPath => $hostPath"
  }

  $content = Get-Content -LiteralPath $hostPath -Raw
  if ($content -notmatch 'hi') {
    throw "Unexpected build output content: $content"
  }
  Write-Host 'ASSERT: build output contains hi'

  Invoke-CapturedCommand -Label '4) Uninstall service' -FilePath $daemonExe -ArgumentList @('--uninstall-service') | Out-Null

  $afterUninstall = Get-ServiceSnapshot
  if ($afterUninstall) {
    throw "Expected service nix-daemon to be removed, but it still exists (State=$($afterUninstall.State))"
  }
  Write-Host 'ASSERT: service removed'

  if (-not (Test-LocalUserAbsent -Name 'nix-builder')) {
    throw 'Expected local user nix-builder to be removed'
  }
  Write-Host 'ASSERT: nix-builder user removed'

  if (Test-FirewallRulePresent -RuleName 'nix_builder_block_outbound') {
    throw 'Expected firewall rule nix_builder_block_outbound to be removed'
  }
  Write-Host 'ASSERT: firewall rule removed'

  Write-Host 'M5 service smoke passed.'
}
finally {
  Remove-Item -LiteralPath $exprPath -Force -ErrorAction SilentlyContinue
}
