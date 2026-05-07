param(
  [string]$NixBinDir = 'nix-current\bin'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location -Path $PSScriptRoot

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class ConsoleControl {
  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool AttachConsole(uint dwProcessId);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool FreeConsole();

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool GenerateConsoleCtrlEvent(uint dwCtrlEvent, uint dwProcessGroupId);

  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern bool SetConsoleCtrlHandler(IntPtr HandlerRoutine, bool Add);
}
"@

function Send-CtrlBreak {
  param(
    [Parameter(Mandatory = $true)][int]$ProcessId
  )

  # 1 = CTRL_BREAK_EVENT
  $CTRL_BREAK_EVENT = 1

  if (-not [ConsoleControl]::AttachConsole([uint32]$ProcessId)) {
    return $false
  }

  try {
    [ConsoleControl]::SetConsoleCtrlHandler([IntPtr]::Zero, $true) | Out-Null
    if (-not [ConsoleControl]::GenerateConsoleCtrlEvent([uint32]$CTRL_BREAK_EVENT, 0)) {
      return $false
    }
    return $true
  }
  finally {
    [ConsoleControl]::FreeConsole() | Out-Null
    [ConsoleControl]::SetConsoleCtrlHandler([IntPtr]::Zero, $false) | Out-Null
  }
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'This smoke must run from an elevated (Administrator) PowerShell session.'
}

$bin = $NixBinDir
if (-not (Test-Path $bin)) {
  throw "Nix bin path not found: $bin"
}

$nixBuildExe = Join-Path $bin 'nix-build.exe'
if (-not (Test-Path $nixBuildExe)) {
  throw "nix-build.exe not found at $nixBuildExe"
}

$daemonExeCandidates = @(
  (Join-Path $bin 'nix-daemon-windows.exe'),
  (Join-Path $bin 'nix-daemon.exe')
)
$daemonExe = $daemonExeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $daemonExe) {
  throw "Could not find daemon binary. Checked: $($daemonExeCandidates -join ', ')"
}

$runId = "{0}-{1}" -f ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()), ([Guid]::NewGuid().ToString('N').Substring(0, 8))
$exprPath = Join-Path $PSScriptRoot "m5-daemon-foreground-$runId.nix"

$expr = @'
derivation {
  name = "m5-daemon-foreground-__RUN_ID__";
  system = builtins.currentSystem;
  builder = "C:\\Windows\\System32\\cmd.exe";
  args = [ "/D" "/Q" "/C" "echo hi>%out%" ];
}
'@
$expr = $expr -replace '__RUN_ID__', $runId
Set-Content -LiteralPath $exprPath -Value $expr -Encoding Ascii

$daemonArgs = @('--service-main', '--foreground')
Write-Host "=== Start foreground daemon ==="
Write-Host ("CMD: {0} {1}" -f $daemonExe, ($daemonArgs -join ' '))
$daemonProcess = Start-Process -FilePath $daemonExe -ArgumentList $daemonArgs -PassThru -WindowStyle Hidden

try {
  $pipeReady = $false
  for ($i = 0; $i -lt 60; $i++) {
    if (Test-Path '\\.\pipe\nix-daemon') {
      $pipeReady = $true
      break
    }
    Start-Sleep -Seconds 1
  }
  if (-not $pipeReady) {
    throw 'Named pipe \\.\pipe\nix-daemon did not appear within 60 seconds.'
  }

  Write-Host "=== Build through daemon ==="
  $oldRemote = $env:NIX_REMOTE
  try {
    $env:NIX_REMOTE = 'daemon'
    $oldErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $output = & $nixBuildExe '--extra-experimental-features' 'windows-builder' '--no-out-link' $exprPath 2>&1 | Out-String
      $exitCode = $LASTEXITCODE
    }
    finally {
      $ErrorActionPreference = $oldErrorActionPreference
    }
    Write-Host "EXIT=$exitCode"
    Write-Host $output
    if ($exitCode -ne 0) {
      throw "nix-build failed with exit code $exitCode"
    }

    $lines = ($output -split "`r?`n") | Where-Object { $_.Trim().Length -gt 0 }
    $outPath = $lines[-1].Trim()
    if ($outPath -notlike '/nix/store/*') {
      throw "Expected daemon-mode build output path to be logical /nix/store/..., got: $outPath"
    }

    $hostOutPath = ($outPath -replace '^/nix/store', 'C:\ProgramData\nix\store').Replace('/', '\')
    if (-not (Test-Path $hostOutPath)) {
      throw "Could not resolve output path from build output: $outPath"
    }

    $content = Get-Content -LiteralPath $hostOutPath -Raw
    if ($content -notmatch 'hi') {
      throw "Unexpected build output content: $content"
    }
    Write-Host "ASSERT: build output contains hi"
  }
  finally {
    $env:NIX_REMOTE = $oldRemote
  }
}
finally {
  Write-Host "=== Stop foreground daemon ==="
  if (-not $daemonProcess.HasExited) {
    $gracefulSignalSent = Send-CtrlBreak -ProcessId $daemonProcess.Id
    if ($gracefulSignalSent) {
      $daemonProcess.WaitForExit(15000) | Out-Null
    }
  }
  if (-not $daemonProcess.HasExited) {
    Stop-Process -Id $daemonProcess.Id
  }
  $daemonProcess.WaitForExit(15000) | Out-Null
  if (-not $daemonProcess.HasExited) {
    throw "foreground daemon did not exit (pid=$($daemonProcess.Id))"
  }
  Remove-Item -LiteralPath $exprPath -Force -ErrorAction SilentlyContinue
}

Write-Host 'M5 daemon foreground smoke passed.'
