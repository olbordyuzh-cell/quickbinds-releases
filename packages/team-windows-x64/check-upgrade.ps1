$ErrorActionPreference = 'Stop'
$r = Get-Content "$PSScriptRoot/release.json" -Raw | ConvertFrom-Json
if ($r.version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid version" }
$base = 'https://srv2235646.hstgr.cloud/download'
function Get-Installer($version, $hash) {
    $name = "QuickBinds-Setup-Windows-x64-$version.exe"
    $path = Join-Path $env:RUNNER_TEMP $name
    Invoke-WebRequest "$base/$name" -OutFile $path
    if ((Get-FileHash $path).Hash -ne $hash) { throw "Hash mismatch for $name" }
    return $path
}
$baseline = Get-Installer '0.4.8' '02eaf7eb7446dcf571abed9020d9390204eb1bed7289fa9fa4077ab0aae346a7'
$installer = Get-Installer $r.version $r.sha256
$reg = 'HKCU:/Software/Microsoft/Windows/CurrentVersion/Uninstall/QuickBinds'
$p = Start-Process $baseline '/S' -PassThru -Wait
if ($p.ExitCode -ne 0 -or (Get-ItemProperty $reg).DisplayVersion -ne '0.4.8') { throw 'Baseline failed' }
$profileDir = Join-Path $env:LOCALAPPDATA QuickBinds
$team = Join-Path $profileDir Team
New-Item $team -ItemType Directory -Force | Out-Null
$session = Join-Path $team session.bin
$library = Join-Path $profileDir library.json
$entropy = [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes('QuickBinds.Team.session'))
$payload = [Text.Encoding]::UTF8.GetBytes('{"Token":"upgrade-test-fixture"}')
[IO.File]::WriteAllBytes($session,[Security.Cryptography.ProtectedData]::Protect($payload,$entropy,'CurrentUser'))
[IO.File]::WriteAllText($library,'{"binds":[{"title":"Upgrade test"}]}')
$libraryHash = (Get-FileHash $library).Hash
$p = Start-Process $installer '/S' -PassThru -Wait
if ($p.ExitCode -ne 0 -or (Get-ItemProperty $reg).DisplayVersion -ne $r.version) { throw 'Upgrade failed' }
$decrypted = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($session),$entropy,'CurrentUser')
if ([Convert]::ToBase64String($decrypted) -ne [Convert]::ToBase64String($payload) -or (Get-FileHash $library).Hash -ne $libraryHash) { throw 'User data changed' }
# Drop these synthetic fixtures before opening the app with its default local library.
Remove-Item $session,$library
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Use an isolated Windows CI runner for the release fixture.' }
$history = [ordered]@{
    schemaVersion = 2; id = [guid]::NewGuid().ToString(); generation = [guid]::NewGuid().ToString()
    settings = @{ quickLanguage = 'ru' }
    binds = @(); categories = @(); profiles = @(); bonusOffers = @(); bonusSites = @(); bonusImportReviews = @()
    languages = @(@{code='ru';name='Русский';enabled=$true},@{code='en';name='Английский';enabled=$true})
    windowsLocalChangeHistory = @(
        @{ Id=1; Actor='Fixture'; created_at='2026-12-05T14:05:00+00:00'; Scope='local'; Kind='updated'; Title='First fixture'; Changes=@(@{Field='Название'; Before='Archived phrase'; After='First fixture'}) },
        @{ Id=2; Actor='Fixture'; created_at='2026-12-06T18:56:00+00:00'; Scope='local'; Kind='updated'; Title='Second fixture.'; Changes=@(@{Field='Название'; Before='Second fixture'; After='Second fixture.'}) }
    )
}
[IO.File]::WriteAllText($library,($history | ConvertTo-Json -Depth 8))

$parent = Start-Process powershell -ArgumentList '-NoProfile','-Command','Start-Sleep 45' -PassThru
$p = Start-Process $installer -ArgumentList '/S',"/QBUPDATE=$($parent.Id)" -PassThru
Start-Sleep 2
if ($p.HasExited) { throw 'Setup did not wait for the old process' }
Stop-Process -Id $parent.Id
if (!$p.WaitForExit(90000) -or $p.ExitCode -ne 0) { throw 'Automatic install failed' }
$deadline = [DateTime]::UtcNow.AddSeconds(30)
do {
    $app = Get-Process QuickBinds -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }
    if ($app) { break }
    Start-Sleep 1
} while ([DateTime]::UtcNow -lt $deadline)
if (!$app) { throw 'Updated app did not reopen a window' }
Write-Output "Windows upgrade from 0.4.8 to $($r.version), DPAPI data, library and relaunch verified."

& powershell.exe -NoProfile -STA -File "$PSScriptRoot/check-history.ps1" -AppPid $app.Id
if ($LASTEXITCODE -ne 0) { throw "History UI test failed ($LASTEXITCODE)" }
