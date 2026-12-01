param([int]$Port = 3082)

# Restart only the test profile. Never touch the desktop profile.
$ErrorActionPreference = 'Stop'
$existing = Get-CimInstance Win32_Process |
  Where-Object { $_.CommandLine -like '*dsh-desktop-host*cli.js*--profile mobiletest*' }
foreach ($process in $existing) {
  Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 2

$env:ELECTRON_RUN_AS_NODE = '1'
$out = Join-Path $env:TEMP 'dsh-mobiletest.out.log'
$err = Join-Path $env:TEMP 'dsh-mobiletest.err.log'
Start-Process -FilePath 'G:\DSH\DeepSeek Harness.exe' `
  -ArgumentList @(
    '--expose-internals',
    'G:\DSH\resources\app.asar\dsh\node_modules\@deepseek-ai\dsh-desktop-host\lib\cli.js',
    '--profile', 'mobiletest',
    '--no-open',
    '--port', "$Port"
  ) `
  -WorkingDirectory 'G:\dsh-harness-mobile-work' `
  -RedirectStandardOutput $out `
  -RedirectStandardError $err `
  -WindowStyle Hidden

for ($i = 0; $i -lt 30; $i++) {
  Start-Sleep -Seconds 1
  $listening = Get-NetTCPConnection -State Listen -LocalPort 9450 -ErrorAction SilentlyContinue
  if ($listening) {
    Write-Output "mobiletest listening on $Port (gateway 9450)"
    exit 0
  }
}
Write-Output "gateway did not start; logs: $out / $err"
Get-Content $err -Tail 20 -ErrorAction SilentlyContinue
exit 1
