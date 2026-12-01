param(
    [string]$Profile = 'mobiletest',
    [string]$DshCli = 'G:\DSH\resources\runtime\cli\bin\dsh.cmd',
    [string]$Node = 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe',
    [string]$Pnpm = 'G:\DSH\resources\runtime\primary-runtime\dependencies\pnpm\bin\pnpm.cjs'
)

$ErrorActionPreference = 'Stop'
$pluginRoot = Split-Path -Parent $PSScriptRoot
Push-Location $pluginRoot
try {
    Write-Host "Building @local/dsh-mobile-gateway ..."
    & $Node (Join-Path $pluginRoot 'node_modules\typescript\bin\tsc') -p tsconfig.json
    if ($LASTEXITCODE -ne 0) { throw 'TypeScript build failed' }

    Write-Host "Packing ..."
    & $Node $Pnpm pack --pack-destination $pluginRoot
    if ($LASTEXITCODE -ne 0) { throw 'pnpm pack failed' }
    $tgz = Get-ChildItem (Join-Path $pluginRoot 'local-dsh-mobile-gateway-*.tgz') |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if ($null -eq $tgz) { throw 'tarball not found' }

    Write-Host "Installing into profile '$Profile' ..."
    & $DshCli plugin --profile $Profile remove '@local/dsh-mobile-gateway' 2>$null | Out-Null
    & $DshCli plugin --profile $Profile add "file:$($tgz.FullName)"
    if ($LASTEXITCODE -ne 0) { throw 'dsh plugin add failed' }

    $profileFile = Join-Path $env:USERPROFILE ".dsh\profiles\$Profile\package.json"
    if (Test-Path $profileFile) {
        $json = Get-Content $profileFile -Raw | ConvertFrom-Json
        if ($null -eq $json.dsh) {
            $json | Add-Member -NotePropertyName dsh -NotePropertyValue ([pscustomobject]@{}) -Force
        }
        if ($null -eq $json.dsh.profile) {
            $json.dsh | Add-Member -NotePropertyName profile -NotePropertyValue ([pscustomobject]@{}) -Force
        }
        if ($null -eq $json.dsh.profile.bundles) {
            $json.dsh.profile | Add-Member -NotePropertyName bundles -NotePropertyValue @() -Force
        }
        $bundles = @($json.dsh.profile.bundles)
        if ($bundles -notcontains '@local/dsh-mobile-gateway') {
            $bundles += '@local/dsh-mobile-gateway'
            $json.dsh.profile.bundles = $bundles
            $json | ConvertTo-Json -Depth 20 | Set-Content $profileFile -Encoding utf8
            Write-Host "Enabled bundle in $profileFile"
        }
    }

    Write-Host ''
    Write-Host "Installed. Restart the DSH profile '$Profile' to load the plugin."
    Write-Host "Panel: http://127.0.0.1:<web-port>/dsh-mobile/  (web profile)"
    Write-Host "       or C:\Users\$env:USERNAME\.dsh\mobile-gateway\panel-url.txt (standalone)"
}
finally {
    Pop-Location
}
