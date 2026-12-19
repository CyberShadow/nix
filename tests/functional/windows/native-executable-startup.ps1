# Run from an elevated PowerShell on a Windows builder VM.
param(
  [Parameter(Mandatory = $true)][string]$NixBinDir
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$bin = (Resolve-Path -LiteralPath $NixBinDir).Path
$nix = Join-Path $bin 'nix.exe'
$root = Join-Path $env:ProgramData ('Nix-native-startup-' + [guid]::NewGuid().ToString('N'))
$store = 'local?root=' + [uri]::EscapeDataString($root.Replace('\', '/'))
$expression = Join-Path $root 'test.nix'
$daemon = Join-Path $root 'nix-daemon-windows.exe'
$source = @'
{ daemon, systemRoot }:
derivation {
  name = "native-executable-startup";
  system = "x86_64-windows";
  allowSubstitutes = false;
  inherit daemon;
  SystemRoot = systemRoot;
  builder = systemRoot + "/System32/WindowsPowerShell/v1.0/powershell.exe";
  args = [ "-NoProfile" "-NonInteractive" "-Command" ''
    $ErrorActionPreference = 'Stop'
    $stdout = Join-Path $env:TEMP 'version'
    $stderr = Join-Path $env:TEMP 'error'
    $process = Start-Process -FilePath $env:daemon -ArgumentList '--version' -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if ($process.ExitCode -ne 0) {
      throw ('nix-daemon-windows --version failed with exit code ' + $process.ExitCode + ': ' + (Get-Content -Raw -LiteralPath $stderr))
    }
    Copy-Item -LiteralPath $stdout -Destination $env:out
  '' ];
}
'@

try {
  [IO.Directory]::CreateDirectory($root) | Out-Null
  # The sandbox account may not be able to read the original installation.
  Copy-Item -LiteralPath (Join-Path $bin 'nix-daemon-windows.exe') -Destination $daemon
  Get-ChildItem -LiteralPath $bin -Filter '*.dll' | Copy-Item -Destination $root
  [IO.File]::WriteAllText($expression, $source)

  $expected = & $nix --version
  if ($LASTEXITCODE -ne 0 -or $expected -notmatch '^nix \(Nix\) (.+)$') {
    throw "Could not determine package version: $expected"
  }
  $expected = 'nix-daemon-windows (Nix) ' + $Matches[1]
  $buildArgs = @(
    '--extra-experimental-features', 'nix-command windows-builder',
    '--store', $store, 'build', '-L', '--no-link', '--print-out-paths',
    '--option', 'substitute', 'false', '--option', 'sandbox', 'true',
    '-f', $expression, '--argstr', 'daemon', $daemon, '--argstr', 'systemRoot',
    $env:SystemRoot.Replace('\', '/')
  )
  $path = & $nix @buildArgs
  if ($LASTEXITCODE -ne 0) {
    throw 'The sandboxed native executable derivation failed'
  }
  $out = Join-Path (Join-Path $root 'nix\store') (Split-Path -Leaf $path)
  $actual = (Get-Content -Raw -LiteralPath $out).Trim()
  if ($actual -cne $expected) {
    throw "Expected '$expected' from the sandboxed daemon, got '$actual'"
  }
  Write-Host $actual
} finally {
  Remove-Item -LiteralPath $root -Recurse -Force
}
