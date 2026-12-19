# Run from an elevated PowerShell on a Windows builder VM.
param(
  [Parameter(Mandatory = $true)][string]$NixExe,
  [ValidateRange(1, 12000)][int]$SeedFiles = 1
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$NixExe = (Resolve-Path -LiteralPath $NixExe).Path
$id = [guid]::NewGuid().ToString('N')
$root = Join-Path $env:ProgramData "Nix-scratch-acl-$id"
$physicalStore = Join-Path $root 'nix\store'
$store = 'local?root=' + [uri]::EscapeDataString($root.Replace('\', '/'))
$fixture = Join-Path $physicalStore 'acl-test-fixture'
$sentinel = Join-Path $fixture '0'
$expression = Join-Path $root 'test.nix'
$buildDir = Join-Path $root 'builds'

function Get-Dacl([string]$Path) {
  (Get-Acl -LiteralPath $Path).GetSecurityDescriptorSddlForm(
    [Security.AccessControl.AccessControlSections]::Access)
}

$source = @'
{ name, fail }:
derivation {
  inherit name;
  system = "x86_64-windows";
  allowSubstitutes = false;
  SystemRoot = "C:\\Windows";
  builder = "C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe";
  args = [ "-NoProfile" "-NonInteractive" "-Command" ''
    $ErrorActionPreference = 'Stop'
    Set-Content -LiteralPath $env:out -Value scratch-ok -Encoding Ascii
    ${if fail then ''
      exit 37
    '' else ""}
  '' ];
}
'@

function Invoke-TestBuild([string]$Name, [bool]$ShouldFail, [switch]$Seeded) {
  $buildArgs = @(
    '--extra-experimental-features', 'nix-command windows-builder',
    '--store', $store, 'build', '-L', '--no-link', '--print-out-paths',
    '--option', 'substitute', 'false', '--option', 'sandbox', 'true',
    '--option', 'keep-failed', 'false', '--option', 'build-dir', $buildDir, '-f', $expression,
    '--argstr', 'name', $Name, '--arg', 'fail', $ShouldFail.ToString().ToLowerInvariant()
  )
  $oldPreference = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $output = @(& $NixExe @buildArgs 2>&1)
    $exitCode = $LASTEXITCODE
    $watch.Stop()
  } finally {
    $ErrorActionPreference = $oldPreference
  }

  Write-Host ('{0}: {1:N3} s' -f $Name, $watch.Elapsed.TotalSeconds)
  $lines = @($output | ForEach-Object { "$_" })
  if ($ShouldFail) {
    if ($exitCode -eq 0 -or ($lines -join ' ') -notmatch 'exit code 37') {
      throw "Expected builder to write its scratch output and exit 37: $lines"
    }
    if (@(Get-ChildItem -LiteralPath $buildDir -Force).Count -ne 0) {
      throw "Failed build left files in the temporary build directory: $buildDir"
    }
  } else {
    $paths = @($lines | Where-Object { $_ -match '^/nix/store/' })
    if ($exitCode -ne 0 -or $paths.Count -ne 1) {
      throw "Expected a registered scratch output: $lines"
    }
    $out = Join-Path $physicalStore (Split-Path -Leaf $paths[0])
    if ((Get-Content -LiteralPath $out -Raw).Trim() -ne 'scratch-ok') {
      throw "Unexpected scratch output content at $out"
    }
  }

  if ((Get-Dacl $physicalStore) -cne $parentDacl) {
    throw "Store root DACL changed after $Name"
  }
  if ($Seeded -and
      ((Get-Dacl $fixture) -cne $fixtureDacl -or (Get-Dacl $sentinel) -cne $sentinelDacl)) {
    throw "An existing store child DACL changed after $Name"
  }
}

try {
  [IO.Directory]::CreateDirectory($physicalStore) | Out-Null
  [IO.File]::WriteAllText($expression, $source)
  $parentDacl = Get-Dacl $physicalStore
  Invoke-TestBuild 'scratch-acl-empty' $false

  [IO.Directory]::CreateDirectory($fixture) | Out-Null
  for ($i = 0; $i -lt $SeedFiles; $i++) {
    [IO.File]::WriteAllText((Join-Path $fixture "$i"), '')
  }
  $fixtureDacl = Get-Dacl $fixture
  $sentinelDacl = Get-Dacl $sentinel
  Invoke-TestBuild 'scratch-acl-seeded' $false -Seeded
  Invoke-TestBuild 'scratch-acl-failure' $true -Seeded
} finally {
  Remove-Item -LiteralPath $root -Recurse -Force
}
