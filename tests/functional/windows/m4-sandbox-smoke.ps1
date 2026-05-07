param(
  [string]$NixBinDir = 'nix-current\bin'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location -Path $PSScriptRoot

$bin = $NixBinDir
if (-not (Test-Path $bin)) {
  throw "Nix bin path not found: $bin"
}

$nixBuildExe = Join-Path $bin 'nix-build.exe'
if (-not (Test-Path $nixBuildExe)) {
  throw "nix-build.exe not found at $nixBuildExe"
}

$nixExe = Join-Path $bin 'nix.exe'
if (-not (Test-Path $nixExe)) {
  throw "nix.exe not found at $nixExe"
}

$runId = "{0}-{1}" -f ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$deniedPath = "C:\Windows\Temp\nix-m4-denied-$runId.txt"
$blockers = New-Object System.Collections.Generic.List[string]
$exprRelDir = "m4-sandbox-exprs-$runId"
$exprDir = Join-Path $PSScriptRoot $exprRelDir

function Invoke-NixBuildCapture {
  param(
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][string[]]$ArgumentList
  )

  Write-Host "=== $Label ==="
  Write-Host ("CMD: {0} {1}" -f $nixBuildExe, ($ArgumentList -join ' '))

  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $output = & $nixBuildExe @ArgumentList 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
    Write-Host "EXIT=$exitCode"
    Write-Host $output
    return @{
      ExitCode = $exitCode
      Output = $output
      Args = $ArgumentList
    }
  }
  finally {
    $ErrorActionPreference = $old
  }
}

function Get-BuildOutputPath {
  param(
    [Parameter(Mandatory = $true)][string]$OutputText
  )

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
  param(
    [Parameter(Mandatory = $true)][string]$StorePath
  )

  if ($StorePath -match '^/nix/store/') {
    return ($StorePath -replace '^/nix/store', 'C:\ProgramData\nix\store').Replace('/', '\')
  }
  return $StorePath
}

function Assert-FailureLike {
  param(
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][hashtable]$Result,
    [Parameter(Mandatory = $true)][string]$Pattern
  )

  if ($Result.ExitCode -eq 0) {
    throw "$Label unexpectedly succeeded"
  }
  if (-not ($Result.Output -match $Pattern)) {
    throw "$Label failed, but expected pattern '$Pattern' not found"
  }
}

function Write-ExprFile {
  param(
    [Parameter(Mandatory = $true)][string]$Name,
    [Parameter(Mandatory = $true)][string]$Content
  )

  if (-not (Test-Path $exprDir)) {
    New-Item -ItemType Directory -Path $exprDir | Out-Null
  }
  $path = Join-Path $exprDir "$Name.nix"
  Set-Content -LiteralPath $path -Value $Content -Encoding Ascii
  return ".\$exprRelDir\$Name.nix"
}

$positiveExpr = @'
derivation {
  name = "m4-sandbox-positive-__RUN_ID__";
  system = builtins.currentSystem;
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "echo hi>%out%" ];
}
'@

$fsExpr = @'
derivation {
  name = "m4-sandbox-fs-write-__RUN_ID__";
  system = builtins.currentSystem;
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "echo blocked>__DENIED_PATH__ && echo fs-ok>%out%" ];
}
'@

$fsNoChrootExpr = @'
derivation {
  name = "m4-sandbox-fs-write-nochroot-__RUN_ID__";
  system = builtins.currentSystem;
  __noChroot = true;
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "echo blocked>__DENIED_PATH__ && echo fs-ok>%out%" ];
}
'@

$netExpr = @'
derivation {
  name = "m4-sandbox-network-__RUN_ID__";
  system = builtins.currentSystem;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows;C:\\Windows\\System32\\Wbem;C:\\Windows\\System32\\WindowsPowerShell\\v1.0";
  PATHEXT = ".COM;.EXE;.BAT;.CMD;.VBS;.VBE;.JS;.JSE;.WSF;.WSH;.MSC";
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "C:\\Windows\\System32\\curl.exe -fsSL https://example.com -o NUL && echo net-ok>%out%" ];
}
'@

$netNoChrootExpr = @'
derivation {
  name = "m4-sandbox-network-nochroot-__RUN_ID__";
  system = builtins.currentSystem;
  __noChroot = true;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows;C:\\Windows\\System32\\Wbem;C:\\Windows\\System32\\WindowsPowerShell\\v1.0";
  PATHEXT = ".COM;.EXE;.BAT;.CMD;.VBS;.VBE;.JS;.JSE;.WSF;.WSH;.MSC";
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "C:\\Windows\\System32\\curl.exe -fsSL https://example.com -o NUL && echo net-ok>%out%" ];
}
'@

$whoamiNoChrootExpr = @'
derivation {
  name = "m4-sandbox-whoami-nochroot-__RUN_ID__";
  system = builtins.currentSystem;
  __noChroot = true;
  SystemRoot = "C:\\Windows";
  windir = "C:\\Windows";
  ComSpec = "C:\\Windows\\System32\\cmd.exe";
  PATH = "C:\\Windows\\System32;C:\\Windows;C:\\Windows\\System32\\Wbem;C:\\Windows\\System32\\WindowsPowerShell\\v1.0";
  PATHEXT = ".COM;.EXE;.BAT;.CMD;.VBS;.VBE;.JS;.JSE;.WSF;.WSH;.MSC";
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "C:\\Windows\\System32\\whoami.exe>%out%" ];
}
'@

$positiveExpr = $positiveExpr -replace '__RUN_ID__', $runId
$fsExpr = $fsExpr -replace '__RUN_ID__', $runId
$fsNoChrootExpr = $fsNoChrootExpr -replace '__RUN_ID__', $runId
$netExpr = $netExpr -replace '__RUN_ID__', $runId
$netNoChrootExpr = $netNoChrootExpr -replace '__RUN_ID__', $runId
$whoamiNoChrootExpr = $whoamiNoChrootExpr -replace '__RUN_ID__', $runId
$deniedPathEscaped = $deniedPath.Replace('\', '\\')
$fsExpr = $fsExpr.Replace('__DENIED_PATH__', $deniedPathEscaped)
$fsNoChrootExpr = $fsNoChrootExpr.Replace('__DENIED_PATH__', $deniedPathEscaped)

if (Test-Path $exprDir) {
  Remove-Item -Recurse -Force $exprDir
}

$positiveExprPath = Write-ExprFile -Name 'positive' -Content $positiveExpr
$fsExprPath = Write-ExprFile -Name 'fs' -Content $fsExpr
$fsNoChrootExprPath = Write-ExprFile -Name 'fs-nochroot' -Content $fsNoChrootExpr
$netExprPath = Write-ExprFile -Name 'net' -Content $netExpr
$netNoChrootExprPath = Write-ExprFile -Name 'net-nochroot' -Content $netNoChrootExpr
$whoamiNoChrootExprPath = Write-ExprFile -Name 'whoami-nochroot' -Content $whoamiNoChrootExpr

Write-Host "=== Version Probe ==="
$version = & $nixBuildExe '--version' 2>&1 | Out-String
$versionCode = $LASTEXITCODE
Write-Host "EXIT=$versionCode"
Write-Host $version
if ($versionCode -ne 0) {
  throw "version probe failed"
}

Remove-Item -Force -ErrorAction SilentlyContinue $deniedPath

$commonEnabled = @(
  '--extra-experimental-features', 'windows-builder',
  '--no-out-link',
  '--option', 'sandbox', 'true'
)

$commonDisabled = @(
  '--extra-experimental-features', 'windows-builder',
  '--no-out-link',
  '--option', 'sandbox', 'false'
)

$positive = Invoke-NixBuildCapture -Label '1) Positive build under sandbox=true' -ArgumentList ($commonEnabled + @($positiveExprPath))
if ($positive.ExitCode -eq 0) {
  $positiveOut = Get-BuildOutputPath -OutputText $positive.Output
  $positiveContent = (Get-Content -Raw (Resolve-StorePathForHostAccess -StorePath $positiveOut))
  if ($positiveContent -notmatch 'hi') {
    $blockers.Add("positive build content mismatch: expected content containing 'hi', got '$positiveContent'")
    Write-Host "BLOCKER: positive build output content did not contain hi"
  }
  else {
    Write-Host "ASSERT: positive build content contained hi"
  }
}
else {
  $blockers.Add("positive build under sandbox=true failed (exit=$($positive.ExitCode))")
  Write-Host "BLOCKER: positive build failed under sandbox=true"
}

Write-Host "=== Dedicated VM ACL preflight/reset ==="
Write-Host ('CMD: icacls C:\Windows\Temp /remove:d "{0}\nix-builder"' -f $env:COMPUTERNAME)
icacls C:\Windows\Temp /remove:d "$env:COMPUTERNAME\nix-builder" | Out-Host
if ($LASTEXITCODE -ne 0) {
  throw "ACL preflight/reset command failed with exit code $LASTEXITCODE"
}

Remove-Item -Force -ErrorAction SilentlyContinue $deniedPath
$fsDenied = Invoke-NixBuildCapture -Label '2) Filesystem negative under sandbox=true' -ArgumentList ($commonEnabled + @($fsExprPath))
if ($fsDenied.ExitCode -eq 0) {
  throw "filesystem negative (sandbox=true) unexpectedly succeeded"
}
if (Test-Path $deniedPath) {
  throw "sandbox=true created denied path unexpectedly: $deniedPath"
}
Write-Host "ASSERT: sandbox=true denied protected-path write and file was not created"

$aclAfterFsDenied = icacls C:\Windows\Temp 2>&1 | Out-String
Write-Host "ACL after sandbox=true protected-write test:"
Write-Host $aclAfterFsDenied
if ($aclAfterFsDenied -match '(?i)nix-builder:\(.*DENY') {
  $blockers.Add("builder ACL cleanup blocker: C:\\Windows\\Temp still contains a nix-builder DENY ACE after sandbox=true protected-write test")
  Write-Host "BLOCKER: stale nix-builder DENY ACE remains after sandbox=true protected-write test"
}
else {
  Write-Host "ASSERT: no nix-builder DENY ACE remains after sandbox=true protected-write test"
}

Remove-Item -Force -ErrorAction SilentlyContinue $deniedPath
$fsDisabled = Invoke-NixBuildCapture -Label '3) Filesystem contrast under sandbox=false' -ArgumentList ($commonDisabled + @($fsExprPath))
if ($fsDisabled.ExitCode -ne 0 -or -not (Test-Path $deniedPath)) {
  $blockers.Add("filesystem contrast blocked: sandbox=false did not create $deniedPath (exit=$($fsDisabled.ExitCode))")
  Write-Host "BLOCKER: filesystem contrast under sandbox=false is blocked by host policy or configuration"
}
else {
  Write-Host "ASSERT: sandbox=false allowed protected-path write"
}
Remove-Item -Force -ErrorAction SilentlyContinue $deniedPath

$netDenied = Invoke-NixBuildCapture -Label '4) Network negative under sandbox=true' -ArgumentList ($commonEnabled + @($netExprPath))
if ($netDenied.ExitCode -eq 0) {
  throw "network negative (sandbox=true) unexpectedly succeeded"
}
Write-Host "ASSERT: sandbox=true network attempt failed (classification deferred to contrast checks)"

$netDisabled = Invoke-NixBuildCapture -Label '5) Network contrast under sandbox=false' -ArgumentList ($commonDisabled + @($netExprPath))
$netDisabledSuccess = $false
if ($netDisabled.ExitCode -ne 0) {
  $blockers.Add("network contrast blocked: sandbox=false network build failed (exit=$($netDisabled.ExitCode))")
  Write-Host "BLOCKER: sandbox=false network attempt failed; VM networking may be unavailable"
}
else {
  $netDisabledOut = Get-BuildOutputPath -OutputText $netDisabled.Output
  $netDisabledContent = (Get-Content -Raw (Resolve-StorePathForHostAccess -StorePath $netDisabledOut)).Trim()
  if ($netDisabledContent -ne 'net-ok') {
    $blockers.Add("network contrast blocked: sandbox=false build succeeded but output content '$netDisabledContent' != net-ok")
    Write-Host "BLOCKER: sandbox=false network output content mismatch"
  }
  else {
    $netDisabledSuccess = $true
    Write-Host "ASSERT: sandbox=false network build succeeded"
  }
}

Remove-Item -Force -ErrorAction SilentlyContinue $deniedPath
$netNoChroot = Invoke-NixBuildCapture -Label '6a) __noChroot=true keeps sandbox but skips firewall' -ArgumentList ($commonEnabled + @($netNoChrootExprPath))
$netNoChrootSuccess = $false
if ($netNoChroot.ExitCode -ne 0) {
  $blockers.Add("__noChroot network contrast blocked: network build failed under __noChroot=true (exit=$($netNoChroot.ExitCode))")
  Write-Host "BLOCKER: __noChroot network attempt failed; cannot prove firewall skip in this VM state"
}
else {
  $netNoChrootOut = Get-BuildOutputPath -OutputText $netNoChroot.Output
  $netNoChrootContent = (Get-Content -Raw (Resolve-StorePathForHostAccess -StorePath $netNoChrootOut)).Trim()
  if ($netNoChrootContent -ne 'net-ok') {
    $blockers.Add("__noChroot network contrast blocked: output content '$netNoChrootContent' != net-ok")
    Write-Host "BLOCKER: __noChroot network output content mismatch"
  }
  else {
    $netNoChrootSuccess = $true
    Write-Host "ASSERT: __noChroot=true allowed network"
  }
}

if ($netDisabledSuccess -or $netNoChrootSuccess) {
  Write-Host "ASSERT: sandbox=true blocked outbound network"
}
else {
  $blockers.Add("network negative under sandbox=true observed, but no contrast proved VM networking outside sandbox")
  Write-Host "BLOCKER: sandbox=true network failure cannot be attributed to sandbox without successful contrast"
}

$fsNoChroot = Invoke-NixBuildCapture -Label '6b) __noChroot=true still denies protected-path writes' -ArgumentList ($commonEnabled + @($fsNoChrootExprPath))
if ($fsNoChroot.ExitCode -eq 0) {
  throw "__noChroot filesystem deny unexpectedly succeeded"
}
if (Test-Path $deniedPath) {
  throw "__noChroot unexpectedly created denied path: $deniedPath"
}
Write-Host "ASSERT: __noChroot=true kept filesystem hardening"

$whoamiNoChroot = Invoke-NixBuildCapture -Label '6c) __noChroot=true still uses nix-builder account' -ArgumentList ($commonEnabled + @($whoamiNoChrootExprPath))
if ($whoamiNoChroot.ExitCode -ne 0) {
  $blockers.Add("__noChroot whoami check blocked: build failed (exit=$($whoamiNoChroot.ExitCode))")
  Write-Host "BLOCKER: __noChroot whoami build failed; cannot prove builder account identity"
}
else {
  $whoamiOutPath = Get-BuildOutputPath -OutputText $whoamiNoChroot.Output
  $whoamiOutput = (Get-Content -Raw (Resolve-StorePathForHostAccess -StorePath $whoamiOutPath)).Trim()
  if ($whoamiOutput -notmatch '(?i)nix-builder') {
    $blockers.Add("__noChroot whoami check blocked: output does not contain nix-builder ('$whoamiOutput')")
    Write-Host "BLOCKER: __noChroot whoami output did not contain nix-builder"
  }
  else {
    Write-Host "ASSERT: __noChroot=true still runs as nix-builder ($whoamiOutput)"
  }
}

if ($blockers.Count -gt 0) {
  Write-Host "=== BLOCKERS ==="
  foreach ($b in $blockers) {
    Write-Host ("- {0}" -f $b)
  }
  if (Test-Path $exprDir) {
    Remove-Item -Recurse -Force $exprDir
  }
  Write-Host "SMOKE_BLOCKED"
  exit 2
}

Write-Host "SMOKE_OK"

if (Test-Path $exprDir) {
  Remove-Item -Recurse -Force $exprDir
}
