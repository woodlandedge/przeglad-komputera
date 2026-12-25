<#
.SYNOPSIS
    Szybki przegląd komputera z Windows. Zapisuje raport HTML zrozumiały dla właściciela firmy.

.DESCRIPTION
    Skrypt tylko czyta ustawienia. Niczego nie zmienia, nie instaluje i niczego nie wysyła przez internet.
    Sprawdza: wsparcie systemu, aktualizacje, miejsce i stan dysków, szyfrowanie, antywirusa, zaporę,
    konta administratorów, stare sposoby dostępu z sieci i nagłe wyłączenia.
    Działa na zwykłym koncie. Uruchomiony jako administrator potrafi sprawdzić trochę więcej.

.PARAMETER Company
    Nazwa firmy, która pojawi się w nagłówku raportu.

.PARAMETER OutputPath
    Folder na raporty. Domyślnie „raporty” obok skryptu.

.PARAMETER NoOpen
    Nie otwiera raportu po zakończeniu.

.PARAMETER Json
    Zapisuje obok raportu także plik JSON z wynikami.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Przeglad-Komputera.ps1 -Company "Stolarnia"

.NOTES
    Autor: Dawid Szempruch, Woodland Edge (https://woodlandedge.pl). Licencja MIT.
    Plik jest zapisany jako UTF-8 z BOM, bo bez tego Windows PowerShell 5.1 psuje polskie znaki.
#>
[CmdletBinding()]
param(
    [string]$Company = '',
    [string]$OutputPath = '',
    [switch]$NoOpen,
    [switch]$Json
)

$ToolVersion = '1.0.0'

# Koniec aktualizacji Windows 11 według Microsoft Learn, stan na 25.12.2026.
# Klucz: numer kompilacji. Home/Pro i Enterprise/Education mają różne terminy.
$WindowsSupport = @{
    22000 = @{ Version = '21H2'; Pro = '2023-10-10'; Enterprise = '2024-10-08' }
    22621 = @{ Version = '22H2'; Pro = '2024-10-08'; Enterprise = '2025-10-14' }
    22631 = @{ Version = '23H2'; Pro = '2025-11-11'; Enterprise = '2026-11-10' }
    26100 = @{ Version = '24H2'; Pro = '2026-10-13'; Enterprise = '2027-10-12' }
    26200 = @{ Version = '25H2'; Pro = '2027-10-12'; Enterprise = '2028-10-10' }
    28000 = @{ Version = '26H1'; Pro = '2028-03-14'; Enterprise = '2029-03-13' }
    26300 = @{ Version = '26H2'; Pro = '2028-10-10'; Enterprise = '2029-10-09' }
}

# ───────────────────────────── Pomocnicze ─────────────────────────────

function ConvertTo-Finding {
    <# Jeden wynik sprawdzenia. Status: ok, warn, urgent albo unknown. #>
    param(
        [Parameter(Mandatory)][string]$Area,
        [Parameter(Mandatory)][ValidateSet('ok', 'warn', 'urgent', 'unknown')][string]$Status,
        [Parameter(Mandatory)][string]$Title,
        [string]$Detail = '',
        [string]$When = ''
    )
    [pscustomobject]@{ Area = $Area; Status = $Status; Title = $Title; Detail = $Detail; When = $When }
}

function Read-Safely {
    <# Zwraca wynik bloku albo $null, gdy odczyt się nie uda. Jeden błąd nie przerywa całego przeglądu. #>
    param([Parameter(Mandatory)][scriptblock]$Script, [string]$Name = '')
    try { & $Script }
    catch {
        Write-Verbose "Nie udało się odczytać: $Name. $($_.Exception.Message)"
        $null
    }
}

function Get-RegistryValue {
    <# Wartość z rejestru albo $null, gdy nie istnieje. #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name)
    $key = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    if ($null -ne $key) { $key.$Name }
}

function Get-EventCount {
    <# Liczba zdarzeń w dzienniku System. Brak zdarzeń to zero, a nie błąd. #>
    param([Parameter(Mandatory)][string]$Provider, [Parameter(Mandatory)][int]$Id, [int]$Days = 30)
    $filter = @{ LogName = 'System'; ProviderName = $Provider; Id = $Id; StartTime = (Get-Date).AddDays(-$Days) }
    try { @(Get-WinEvent -FilterHashtable $filter -ErrorAction Stop).Count }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { 0 } else { throw }
    }
}

function Format-Day {
    param([Parameter(Mandatory)][int]$Count)
    if ($Count -eq 1) { '1 dzień' } else { "$Count dni" }
}

# ───────────────────────────── Odczyt danych ─────────────────────────────

function Get-OsData {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    [pscustomobject]@{
        Caption   = $os.Caption
        Build     = [int]$os.BuildNumber
        EditionId = [string](Get-RegistryValue -Path $key -Name 'EditionID')
        IsServer  = ($os.ProductType -ne 1)
    }
}

function Get-UpdateData {
    # Historia Windows Update nie zależy od formatu daty w systemie, w odróżnieniu od Get-HotFix.
    $dates = @()
    $history = Read-Safely -Name 'historia Windows Update' -Script {
        $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
        $total = $searcher.GetTotalHistoryCount()
        if ($total -gt 0) {
            $searcher.QueryHistory(0, [Math]::Min($total, 200)) |
                Where-Object { $_.ResultCode -eq 2 -and $_.Operation -eq 1 -and $_.Title -notmatch 'KB2267602|Defender|Security Intelligence' } |
                ForEach-Object { $_.Date }
        }
    }
    if ($history) { $dates += @($history) }
    $hotfix = Read-Safely -Name 'Get-HotFix' -Script {
        Get-HotFix -ErrorAction Stop | ForEach-Object { $_.InstalledOn } | Where-Object { $_ }
    }
    if ($hotfix) { $dates += @($hotfix) }

    $pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    [pscustomobject]@{
        LastInstalled = ($dates | Sort-Object -Descending | Select-Object -First 1)
        RebootPending = $pending
    }
}

function Get-VolumeData {
    Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop |
        Where-Object { $_.Size -gt 8GB } |
        ForEach-Object {
            [pscustomobject]@{
                Drive       = $_.DeviceID
                SizeGB      = [Math]::Round($_.Size / 1GB)
                FreeGB      = [Math]::Round($_.FreeSpace / 1GB, 1)
                FreePercent = [Math]::Round(100 * $_.FreeSpace / $_.Size)
            }
        }
}

function Get-DiskHealthData {
    $disks = Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
        [pscustomobject]@{ Name = $_.FriendlyName; Health = [string]$_.HealthStatus }
    }
    [pscustomobject]@{
        Disks     = @($disks)
        BadBlocks = Read-Safely -Name 'błędy dysku' -Script { Get-EventCount -Provider 'disk' -Id 7 }
    }
}

function Get-EncryptionData {
    # Ta właściwość Eksploratora pokazuje stan BitLockera bez uprawnień administratora i bez odczytu kluczy.
    $folder = (New-Object -ComObject Shell.Application).NameSpace($env:SystemDrive)
    [pscustomobject]@{ Drive = $env:SystemDrive; State = $folder.Self.ExtendedProperty('System.Volume.BitLockerProtection') }
}

function Get-AntivirusData {
    $products = Read-Safely -Name 'Centrum zabezpieczeń' -Script {
        Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop
    }
    if ($products) {
        return @($products | ForEach-Object { ConvertFrom-ProductState -Name $_.displayName -State $_.productState })
    }
    # Windows Server nie ma Centrum zabezpieczeń, więc pytamy sam program Defender.
    $status = Get-MpComputerStatus -ErrorAction Stop
    @([pscustomobject]@{
            Name     = 'Microsoft Defender'
            Enabled  = [bool]$status.RealTimeProtectionEnabled
            UpToDate = ($status.AntivirusSignatureAge -le 7)
        })
}

function ConvertFrom-ProductState {
    <# productState to liczba: środkowy bajt mówi, czy ochrona działa, a ostatni, czy bazy są aktualne. #>
    param([string]$Name, [Parameter(Mandatory)][long]$State)
    [pscustomobject]@{
        Name     = $Name
        Enabled  = ((($State -shr 8) -band 0xF0) -eq 0x10)
        UpToDate = (($State -band 0xF0) -eq 0)
    }
}

function Get-FirewallData {
    Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop | ForEach-Object {
        [pscustomobject]@{ Name = [string]$_.Name; Enabled = ([string]$_.Enabled -eq 'True') }
    }
}

function Get-AccountData {
    $adminSid = 'S-1-5-32-544'
    $group = (New-Object System.Security.Principal.SecurityIdentifier($adminSid)).Translate([System.Security.Principal.NTAccount]).Value
    $group = $group.Split('\')[-1]
    $members = @(([ADSI]"WinNT://$env:COMPUTERNAME/$group,group").psbase.Invoke('Members') | ForEach-Object {
            $_.GetType().InvokeMember('Name', 'GetProperty', $null, $_, $null)
        })
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    [pscustomobject]@{
        Admins         = $members
        # Claims widzi też grupę odebraną przez UAC, dlatego wynik jest ten sam z podniesieniem uprawnień i bez.
        CurrentIsAdmin = (@($identity.Claims | Where-Object { $_.Value -eq $adminSid }).Count -gt 0)
    }
}

function Get-RemoteAccessData {
    $smbDriver = 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10'
    $terminal = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
    [pscustomobject]@{
        Smb1 = (Test-Path $smbDriver) -and ((Get-RegistryValue -Path $smbDriver -Name 'Start') -ne 4)
        Rdp  = ((Get-RegistryValue -Path $terminal -Name 'fDenyTSConnections') -eq 0)
        Nla  = ((Get-RegistryValue -Path "$terminal\WinStations\RDP-Tcp" -Name 'UserAuthentication') -eq 1)
    }
}

function Get-StabilityData {
    [pscustomobject]@{ SuddenStops = (Get-EventCount -Provider 'Microsoft-Windows-Kernel-Power' -Id 41) }
}

function Get-BackupHint {
    $known = 'Veeam|Acronis|Macrium|Duplicati|UrBackup|Cobian|Iperius|Synology|Uranium|FBackup|AOMEI|EaseUS|Datto|Carbonite'
    $names = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $known } | ForEach-Object { $_.DisplayName })
    if ([Environment]::GetFolderPath('MyDocuments') -like '*OneDrive*') { $names += 'Dokumenty w OneDrive' }
    $names
}

# ───────────────────────────── Ocena ─────────────────────────────
# Te funkcje dostają gotowe dane i nie dotykają systemu, dlatego da się je testować na każdym komputerze.

function Test-WindowsSupport {
    param($Os, [datetime]$Today = (Get-Date))
    $area = 'System'
    if ($null -eq $Os) { return ConvertTo-Finding $area unknown 'Nie udało się odczytać wersji systemu' }
    if ($Os.IsServer -or $Os.EditionId -match 'EnterpriseS') {
        return ConvertTo-Finding $area unknown "$($Os.Caption): sprawdź termin wsparcia ręcznie" 'Serwery i wydania LTSC mają własny kalendarz wsparcia.'
    }
    $noFixes = 'Nowe luki nie są już łatane. Z czasem łatwiej o włamanie, a część programów przestanie działać.'
    if ($Os.Build -lt 22000) {
        return ConvertTo-Finding $area urgent 'Windows 10 lub starszy' "$noFixes Jeśli firma ma wykupione przedłużone aktualizacje (ESU), sprawdź, do kiedy." 'w tym miesiącu'
    }
    $release = $WindowsSupport[$Os.Build]
    if ($null -eq $release) {
        return ConvertTo-Finding $area unknown "Windows 11, kompilacja $($Os.Build): skrypt nie zna tej wersji" 'Pobierz nowszą wersję skryptu albo sprawdź termin wsparcia na stronie Microsoftu.'
    }
    $column = 'Pro'
    if ($Os.EditionId -match '^(Enterprise|Education|IoTEnterprise)') { $column = 'Enterprise' }
    $end = [datetime]::ParseExact($release[$column], 'yyyy-MM-dd', [cultureinfo]::InvariantCulture)
    $label = "Windows 11 $($release.Version)"
    $endText = $end.ToString('dd.MM.yyyy')
    if ($Today.Date -gt $end) {
        return ConvertTo-Finding $area urgent "$label nie dostaje aktualizacji od $endText" $noFixes 'w tym tygodniu'
    }
    if (($end - $Today.Date).Days -le 90) {
        return ConvertTo-Finding $area warn "$label dostaje aktualizacje tylko do $endText" 'Potem nowe luki nie będą łatane. Lepiej przejść na nowszą wersję spokojnie, przed terminem.' 'w tym miesiącu'
    }
    ConvertTo-Finding $area ok "$label dostaje aktualizacje do $endText"
}

function Test-Update {
    param($Update, [datetime]$Today = (Get-Date))
    $area = 'Aktualizacje'
    if ($null -eq $Update) { return ConvertTo-Finding $area unknown 'Nie udało się odczytać historii aktualizacji' }
    if ($Update.RebootPending) {
        ConvertTo-Finding $area warn 'Aktualizacje czekają na ponowne uruchomienie' 'Dopóki komputer nie wystartuje od nowa, poprawki nie działają.' 'dziś po pracy'
    }
    if ($null -eq $Update.LastInstalled) {
        return ConvertTo-Finding $area unknown 'Brak zapisanych aktualizacji' 'Zajrzyj do Ustawienia > Windows Update > Historia aktualizacji.'
    }
    $days = [int][Math]::Floor(($Today.Date - ([datetime]$Update.LastInstalled).Date).TotalDays)
    if ($days -lt 0) { $days = 0 }
    $date = ([datetime]$Update.LastInstalled).ToString('dd.MM.yyyy')
    $risk = 'Poprawki wychodzą co miesiąc. Bez nich komputer jest otwarty na znane już ataki.'
    if ($days -gt 90) { return ConvertTo-Finding $area urgent "Ostatnia aktualizacja $date, $(Format-Day $days) temu" $risk 'w tym tygodniu' }
    if ($days -gt 45) { return ConvertTo-Finding $area warn "Ostatnia aktualizacja $date, $(Format-Day $days) temu" $risk 'w tym miesiącu' }
    ConvertTo-Finding $area ok "Aktualizacje się instalują, ostatnia $date"
}

function Test-DiskSpace {
    param($Volumes)
    $area = 'Miejsce na dysku'
    if (-not $Volumes) { return ConvertTo-Finding $area unknown 'Nie udało się odczytać dysków' }
    foreach ($volume in @($Volumes)) {
        $free = ([string]$volume.FreeGB).Replace('.', ',')
        $left = "Dysk $($volume.Drive) ma $free GB wolnego z $($volume.SizeGB) GB"
        if ($volume.FreePercent -lt 10 -and $volume.FreeGB -lt 10) {
            ConvertTo-Finding $area urgent $left 'Komputer zwalnia, aktualizacje się nie zmieszczą, a programy mogą nie zapisać danych.' 'w tym tygodniu'
        }
        elseif ($volume.FreePercent -lt 15 -and $volume.FreeGB -lt 50) {
            ConvertTo-Finding $area warn $left 'Za kilka miesięcy może zabraknąć miejsca na pracę i aktualizacje.' 'w tym miesiącu'
        }
        else { ConvertTo-Finding $area ok $left }
    }
}

function Test-DiskHealth {
    param($Health)
    $area = 'Stan dysku'
    if ($null -eq $Health -or -not $Health.Disks) { return ConvertTo-Finding $area unknown 'Nie udało się odczytać stanu dysków' }
    $bad = @($Health.Disks | Where-Object { $_.Health -and $_.Health -ne 'Healthy' })
    if ($bad.Count -gt 0) {
        return ConvertTo-Finding $area urgent "Dysk zgłasza problem: $(($bad | ForEach-Object { $_.Name }) -join ', ')" 'Może przestać działać w każdej chwili. Najpierw kopia danych, potem wymiana.' 'od razu'
    }
    if ($Health.BadBlocks -gt 0) {
        return ConvertTo-Finding $area urgent "Błędy odczytu z dysku w ostatnich 30 dniach: $($Health.BadBlocks)" 'To częsty znak, że dysk się kończy. Najpierw kopia danych, potem dokładny test.' 'od razu'
    }
    ConvertTo-Finding $area ok 'Dyski nie zgłaszają problemów'
}

function Test-Encryption {
    param($Encryption)
    $area = 'Szyfrowanie'
    $state = 0
    if ($null -ne $Encryption -and $null -ne $Encryption.State) { $state = [int]$Encryption.State }
    switch ($state) {
        { $_ -in 1, 3, 6 } { return ConvertTo-Finding $area ok "Dysk $($Encryption.Drive) jest zaszyfrowany" }
        2 { return ConvertTo-Finding $area warn "Dysk $($Encryption.Drive) nie jest zaszyfrowany" 'Kto ukradnie albo znajdzie komputer, odczyta z niego wszystkie pliki. Przed włączeniem zapisz klucz odzyskiwania poza tym komputerem.' 'w tym miesiącu' }
        { $_ -in 4, 5 } { return ConvertTo-Finding $area warn "Szyfrowanie dysku $($Encryption.Drive) jest wstrzymane albo wyłączane" 'Dane nie są teraz chronione. Sprawdź, dlaczego szyfrowanie zatrzymano.' 'w tym tygodniu' }
        default { return ConvertTo-Finding $area unknown 'Nie udało się sprawdzić szyfrowania dysku' 'Zajrzyj do Panel sterowania > Szyfrowanie dysków funkcją BitLocker.' }
    }
}

function Test-AntivirusProduct {
    param($Products)
    $area = 'Antywirus'
    if (-not $Products) { return ConvertTo-Finding $area unknown 'Nie udało się sprawdzić antywirusa' }
    $active = @(@($Products) | Where-Object { $_.Enabled })
    if ($active.Count -eq 0) {
        return ConvertTo-Finding $area urgent 'Żaden antywirus nie działa' 'Jeden zawirusowany załącznik może zablokować pliki na tym komputerze i w całej sieci.' 'od razu'
    }
    $names = ($active | ForEach-Object { $_.Name }) -join ', '
    if (@($active | Where-Object { $_.UpToDate }).Count -eq 0) {
        return ConvertTo-Finding $area warn "$names działa, ale ma stare bazy wirusów" 'Nie rozpozna nowych zagrożeń.' 'w tym tygodniu'
    }
    ConvertTo-Finding $area ok "$names działa i ma aktualne bazy"
}

function Test-Firewall {
    param($Profiles)
    $area = 'Zapora'
    if (-not $Profiles) { return ConvertTo-Finding $area unknown 'Nie udało się sprawdzić zapory' }
    $off = @(@($Profiles) | Where-Object { -not $_.Enabled })
    if ($off.Count -eq 0) { return ConvertTo-Finding $area ok 'Zapora Windows jest włączona' }
    $labels = @{ Domain = 'firmowa z domeną'; Private = 'prywatna'; Public = 'publiczna' }
    $names = ($off | ForEach-Object { if ($labels.ContainsKey($_.Name)) { $labels[$_.Name] } else { $_.Name } }) -join ', '
    ConvertTo-Finding $area warn "Zapora Windows jest wyłączona dla sieci: $names" 'Inne urządzenia w sieci mogą łączyć się z tym komputerem. Sprawdź, czy nie zastępuje jej zapora z antywirusa.' 'w tym tygodniu'
}

function Test-Account {
    param($Account)
    $area = 'Konta'
    if ($null -eq $Account) { return ConvertTo-Finding $area unknown 'Nie udało się sprawdzić kont' }
    $clean = $true
    if ($Account.CurrentIsAdmin) {
        $clean = $false
        ConvertTo-Finding $area warn 'To konto ma uprawnienia administratora' 'Wirus uruchomiony na takim koncie może zmienić cały system. Do codziennej pracy wystarczy zwykłe konto.' 'w tym miesiącu'
    }
    $admins = @($Account.Admins)
    if ($admins.Count -gt 3) {
        $clean = $false
        ConvertTo-Finding $area warn "Administratorów jest $($admins.Count): $($admins -join ', ')" 'Sprawdź, czy każde z tych kont jest potrzebne i czy nie należy do kogoś, kto już nie pracuje.' 'w tym miesiącu'
    }
    if ($clean) { ConvertTo-Finding $area ok 'Do codziennej pracy służy zwykłe konto, a administratorów jest niewielu' }
}

function Test-RemoteAccess {
    param($Remote)
    $area = 'Dostęp z sieci'
    if ($null -eq $Remote) { return ConvertTo-Finding $area unknown 'Nie udało się sprawdzić dostępu z sieci' }
    $clean = $true
    if ($Remote.Smb1) {
        $clean = $false
        ConvertTo-Finding $area warn 'Włączony jest stary sposób udostępniania plików (SMB 1)' 'Przez niego rozchodził się WannaCry. Zwykle trzyma go stary skaner lub dysk sieciowy, więc sprawdź je przed wyłączeniem.' 'w tym miesiącu'
    }
    if ($Remote.Rdp -and -not $Remote.Nla) {
        $clean = $false
        ConvertTo-Finding $area urgent 'Zdalny pulpit działa bez uwierzytelniania na poziomie sieci' 'Każdy, kto dosięgnie tego komputera, zobaczy ekran logowania i może próbować haseł.' 'od razu'
    }
    elseif ($Remote.Rdp) {
        $clean = $false
        ConvertTo-Finding $area warn 'Zdalny pulpit jest włączony' 'Sprawdź, czy ktoś go używa i czy nie jest wystawiony do internetu na routerze.' 'w tym tygodniu'
    }
    if ($clean) { ConvertTo-Finding $area ok 'Zdalny pulpit i stare udostępnianie plików są wyłączone' }
}

function Test-Stability {
    param($Stability)
    $area = 'Stabilność'
    if ($null -eq $Stability) { return ConvertTo-Finding $area unknown 'Nie udało się odczytać dziennika zdarzeń' }
    if ($Stability.SuddenStops -ge 3) {
        return ConvertTo-Finding $area warn "Nagłe wyłączenia w ostatnich 30 dniach: $($Stability.SuddenStops)" 'Przyczyną bywa zasilacz, przegrzewanie albo wyłączanie przyciskiem. Przy każdym można stracić otwarte pliki.' 'w tym miesiącu'
    }
    ConvertTo-Finding $area ok 'Komputer nie wyłącza się nagle'
}

function Test-Backup {
    param($Hints)
    $found = 'Nie widzę żadnego znanego programu do kopii.'
    if ($Hints) { $found = "Widzę: $(@($Hints) -join ', ')." }
    ConvertTo-Finding 'Kopie zapasowe' unknown 'Zapytaj, gdzie są kopie i kiedy ostatnio coś z nich odzyskano' "$found Skrypt nie potwierdzi, że kopia naprawdę działa. Potwierdzi to tylko próbne odzyskanie pliku."
}

# ───────────────────────────── Raport ─────────────────────────────

function ConvertTo-ReportHtml {
    param([Parameter(Mandatory)][object[]]$Findings, [Parameter(Mandatory)]$Info)
    $encode = { param($Text) [System.Net.WebUtility]::HtmlEncode([string]$Text) }
    $good = @($Findings | Where-Object { $_.Status -eq 'ok' })
    $bad = @($Findings | Where-Object { $_.Status -eq 'urgent' }) + @($Findings | Where-Object { $_.Status -eq 'warn' })
    $ask = @($Findings | Where-Object { $_.Status -eq 'unknown' })
    $urgent = @($Findings | Where-Object { $_.Status -eq 'urgent' }).Count

    if ($urgent -gt 0) { $summary = "Pilne sprawy: $urgent. Zacznij od pierwszej w tabeli." }
    elseif ($bad.Count -gt 0) { $summary = 'Nic nie pali się od razu, ale kilka rzeczy warto poprawić.' }
    else { $summary = 'Podstawy są w porządku.' }

    $goodRows = ($good | ForEach-Object { "      <li>$(& $encode $_.Title)</li>" }) -join "`n"
    $badRows = ($bad | ForEach-Object {
            "        <tr class=`"$($_.Status)`"><td>$(& $encode $_.Title)</td><td>$(& $encode $_.Detail)</td><td>$(& $encode $_.When)</td></tr>"
        }) -join "`n"
    $askRows = ($ask | ForEach-Object { "      <li><strong>$(& $encode $_.Title)</strong><br>$(& $encode $_.Detail)</li>" }) -join "`n"

    $sections = @()
    if ($bad.Count -gt 0) {
        $sections += "    <h2>Co może sprawić kłopot</h2>`n    <table>`n      <thead><tr><th>Co widać</th><th>Co się może stać</th><th>Kiedy to zrobić</th></tr></thead>`n      <tbody>`n$badRows`n      </tbody>`n    </table>"
    }
    if ($good.Count -gt 0) { $sections += "    <h2>Co jest w porządku</h2>`n    <ul class=`"good`">`n$goodRows`n    </ul>" }
    if ($ask.Count -gt 0) { $sections += "    <h2>Co trzeba sprawdzić samemu</h2>`n    <ul class=`"ask`">`n$askRows`n    </ul>" }

    $title = 'Przegląd komputera'
    if ($Info.Company) { $title = "Przegląd komputera: $($Info.Company)" }
    $rights = 'zwykłe konto'
    if ($Info.Elevated) { $rights = 'administrator' }
    @"
<!DOCTYPE html>
<html lang="pl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$(& $encode $title)</title>
<style>
  body { margin: 0; background: #E6ECE7; color: #142620; font: 16px/1.55 "Segoe UI", system-ui, sans-serif; }
  main { max-width: 860px; margin: 32px auto; padding: 48px; background: #F7F9F6; border-top: 6px solid #4C6B3C; box-sizing: border-box; }
  h1 { margin: 0; font-size: 32px; line-height: 1.2; }
  h2 { margin: 40px 0 0; font-size: 21px; }
  .about, footer { color: #5B6E63; }
  .about { margin: 8px 0 0; }
  .summary { margin: 24px 0 0; font-size: 18px; }
  table { width: 100%; border-collapse: collapse; margin-top: 12px; }
  th { text-align: left; padding: 8px 16px 8px 0; border-bottom: 2px solid #142620; }
  td { vertical-align: top; padding: 14px 16px 14px 0; border-bottom: 1px solid #9DB09A; }
  td:first-child { width: 34%; font-weight: 600; }
  td:last-child { width: 18%; padding-right: 0; }
  .urgent td:last-child { color: #9C2B1F; font-weight: 600; }
  ul { margin: 12px 0 0; padding-left: 22px; }
  li { padding: 5px 0; }
  .good li::marker { content: "\2713\00a0\00a0"; color: #4C6B3C; font-weight: 700; }
  footer { margin-top: 40px; padding-top: 16px; border-top: 1px solid #9DB09A; font-size: 14px; }
  a { color: #4C6B3C; }
  @media (max-width: 620px) { main { margin: 0; padding: 24px; } thead { display: none; } tr, td, td:first-child, td:last-child { display: block; width: auto; } tr { padding: 12px 0; border-bottom: 1px solid #9DB09A; } td { padding: 2px 0; border: 0; } }
  @media print { body { background: #fff; } main { margin: 0; padding: 0; border: 0; } tr, li { break-inside: avoid; } }
</style>
</head>
<body>
  <main>
    <h1>$(& $encode $title)</h1>
    <p class="about">$(& $encode $Info.Computer), $(& $encode $Info.System), $(& $encode $Info.Date)</p>
    <p class="summary">$(& $encode $summary)</p>
$($sections -join "`n")
    <footer>
      Skrypt tylko odczytał ustawienia. Niczego nie zmienił i niczego nie wysłał. Uruchomiono: $rights, wersja $(& $encode $Info.Version).<br>
      Raport zawiera nazwę komputera i nazwy kont, więc traktuj go jak dokument firmowy.<br>
      Narzędzie: <a href="https://github.com/woodlandedge/przeglad-komputera">Woodland Edge, przeglad-komputera</a>
    </footer>
  </main>
</body>
</html>
"@
}

function Get-AllFinding {
    $steps = @(
        @{ Name = 'system'; Run = { Test-WindowsSupport -Os (Read-Safely -Name 'system' -Script { Get-OsData }) } }
        @{ Name = 'aktualizacje'; Run = { Test-Update -Update (Read-Safely -Name 'aktualizacje' -Script { Get-UpdateData }) } }
        @{ Name = 'miejsce na dysku'; Run = { Test-DiskSpace -Volumes (Read-Safely -Name 'dyski' -Script { Get-VolumeData }) } }
        @{ Name = 'stan dysków'; Run = { Test-DiskHealth -Health (Read-Safely -Name 'stan dysków' -Script { Get-DiskHealthData }) } }
        @{ Name = 'szyfrowanie'; Run = { Test-Encryption -Encryption (Read-Safely -Name 'szyfrowanie' -Script { Get-EncryptionData }) } }
        @{ Name = 'antywirus'; Run = { Test-AntivirusProduct -Products (Read-Safely -Name 'antywirus' -Script { Get-AntivirusData }) } }
        @{ Name = 'zapora'; Run = { Test-Firewall -Profiles (Read-Safely -Name 'zapora' -Script { Get-FirewallData }) } }
        @{ Name = 'konta'; Run = { Test-Account -Account (Read-Safely -Name 'konta' -Script { Get-AccountData }) } }
        @{ Name = 'dostęp z sieci'; Run = { Test-RemoteAccess -Remote (Read-Safely -Name 'dostęp z sieci' -Script { Get-RemoteAccessData }) } }
        @{ Name = 'stabilność'; Run = { Test-Stability -Stability (Read-Safely -Name 'stabilność' -Script { Get-StabilityData }) } }
        @{ Name = 'kopie zapasowe'; Run = { Test-Backup -Hints (Read-Safely -Name 'kopie' -Script { Get-BackupHint }) } }
    )
    $index = 0
    foreach ($step in $steps) {
        $index++
        Write-Progress -Activity 'Przegląd komputera' -Status "Sprawdzam: $($step.Name)" -PercentComplete (100 * $index / $steps.Count)
        & $step.Run
    }
    Write-Progress -Activity 'Przegląd komputera' -Completed
}

function Invoke-Review {
    param([string]$Company, [string]$OutputPath, [switch]$NoOpen, [switch]$Json)
    if ($env:OS -ne 'Windows_NT') { throw 'Skrypt działa tylko w systemie Windows.' }
    if (-not $OutputPath) { $OutputPath = Join-Path $PSScriptRoot 'raporty' }
    $null = New-Item -ItemType Directory -Path $OutputPath -Force
    $now = Get-Date
    $findings = @(Get-AllFinding)
    $identity = [System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()
    $info = [pscustomobject]@{
        Company  = $Company
        Computer = $env:COMPUTERNAME
        System   = [string](Read-Safely -Name 'nazwa systemu' -Script { (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Caption })
        Date     = $now.ToString('dd.MM.yyyy HH:mm')
        Elevated = $identity.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
        Version  = $ToolVersion
    }
    $base = Join-Path (Resolve-Path $OutputPath).Path ('{0}_{1}' -f $env:COMPUTERNAME, $now.ToString('yyyy-MM-dd_HHmm'))
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText("$base.html", (ConvertTo-ReportHtml -Findings $findings -Info $info), $utf8)
    if ($Json) {
        $data = [pscustomobject]@{ Info = $info; Findings = $findings }
        [System.IO.File]::WriteAllText("$base.json", ($data | ConvertTo-Json -Depth 5), $utf8)
    }
    if (-not $NoOpen) { Start-Process "$base.html" }
    Write-Output "Raport: $base.html"
}

# Przy wczytaniu kropką (testy) definiujemy tylko funkcje, bez uruchamiania przeglądu.
if ($MyInvocation.InvocationName -ne '.') {
    Invoke-Review -Company $Company -OutputPath $OutputPath -NoOpen:$NoOpen -Json:$Json
}
