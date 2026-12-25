# Tworzy przyklad/raport.html z wymyślonych danych. Używa tych samych funkcji co prawdziwy przegląd.
. (Join-Path $PSScriptRoot '../Przeglad-Komputera.ps1')

$today = [datetime]'2026-12-25'
$findings = @(
    Test-WindowsSupport -Today $today -Os ([pscustomobject]@{ Caption = 'Windows 11 Pro'; Build = 26100; EditionId = 'Professional'; IsServer = $false })
    Test-Update -Today $today -Update ([pscustomobject]@{ LastInstalled = [datetime]'2026-10-13'; RebootPending = $false })
    Test-DiskSpace -Volumes ([pscustomobject]@{ Drive = 'C:'; SizeGB = 237; FreeGB = 28.4; FreePercent = 12 })
    Test-DiskHealth -Health ([pscustomobject]@{ Disks = @([pscustomobject]@{ Name = 'SSD'; Health = 'Healthy' }); BadBlocks = 0 })
    Test-Encryption -Encryption ([pscustomobject]@{ Drive = 'C:'; State = 2 })
    Test-AntivirusProduct -Products @([pscustomobject]@{ Name = 'Microsoft Defender'; Enabled = $true; UpToDate = $true })
    Test-Firewall -Profiles @([pscustomobject]@{ Name = 'Private'; Enabled = $true })
    Test-Account -Account ([pscustomobject]@{ Admins = @('Biuro'); CurrentIsAdmin = $true })
    Test-RemoteAccess -Remote ([pscustomobject]@{ Smb1 = $false; Rdp = $false; Nla = $true })
    Test-Stability -Stability ([pscustomobject]@{ SuddenStops = 0 })
    Test-Backup -Hints @()
)
$info = [pscustomobject]@{
    Company = 'Stolarnia (firma wymyślona)'; Computer = 'BIURO-01'; System = 'Windows 11 Pro'
    Date = '25.12.2026 16:20'; Elevated = $false; Version = $ToolVersion
}
$path = Join-Path $PSScriptRoot '../przyklad/raport.html'
[System.IO.File]::WriteAllText($path, (ConvertTo-ReportHtml -Findings $findings -Info $info), (New-Object System.Text.UTF8Encoding($false)))
