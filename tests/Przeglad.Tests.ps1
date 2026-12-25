# Testy oceny wyników i raportu (Pester 5). Nie czytają ustawień komputera, więc działają wszędzie.

BeforeAll {
    . (Join-Path $PSScriptRoot '../Przeglad-Komputera.ps1')
    $today = [datetime]'2026-12-25'

    function New-Os([int]$Build, [string]$EditionId = 'Professional', [bool]$IsServer = $false) {
        [pscustomobject]@{ Caption = 'Windows testowy'; Build = $Build; EditionId = $EditionId; IsServer = $IsServer }
    }
}

Describe 'Wsparcie systemu' {
    It 'Windows 10 jest pilny' {
        (Test-WindowsSupport -Os (New-Os 19045) -Today $today).Status | Should -Be 'urgent'
    }
    It 'Windows 11 24H2 Pro po 13.10.2026 jest pilny' {
        $result = Test-WindowsSupport -Os (New-Os 26100) -Today $today
        $result.Status | Should -Be 'urgent'
        $result.Title | Should -Match '13\.10\.2026'
    }
    It 'ten sam Windows w wydaniu Enterprise jest w porządku' {
        (Test-WindowsSupport -Os (New-Os 26100 'Enterprise') -Today $today).Status | Should -Be 'ok'
    }
    It 'w dniu końca wsparcia jeszcze ostrzega, a dzień później jest pilny' {
        (Test-WindowsSupport -Os (New-Os 26200) -Today ([datetime]'2027-10-12')).Status | Should -Be 'warn'
        (Test-WindowsSupport -Os (New-Os 26200) -Today ([datetime]'2027-10-13')).Status | Should -Be 'urgent'
    }
    It 'nieznana kompilacja, LTSC i serwer trafiają do ręcznego sprawdzenia' {
        (Test-WindowsSupport -Os (New-Os 29999) -Today $today).Status | Should -Be 'unknown'
        (Test-WindowsSupport -Os (New-Os 26100 'EnterpriseS') -Today $today).Status | Should -Be 'unknown'
        (Test-WindowsSupport -Os (New-Os 26100 'ServerStandard' $true) -Today $today).Status | Should -Be 'unknown'
    }
}

Describe 'Aktualizacje' {
    It 'ocenia wiek ostatniej aktualizacji: <Days> dni to <Status>' -TestCases @(
        @{ Days = 10; Status = 'ok' }
        @{ Days = 45; Status = 'ok' }
        @{ Days = 46; Status = 'warn' }
        @{ Days = 91; Status = 'urgent' }
    ) {
        param($Days, $Status)
        $data = [pscustomobject]@{ LastInstalled = $today.AddDays(-$Days); RebootPending = $false }
        (Test-Update -Update $data -Today $today).Status | Should -Be $Status
    }
    It 'oczekujące uruchomienie to osobna uwaga' {
        $data = [pscustomobject]@{ LastInstalled = $today; RebootPending = $true }
        @(Test-Update -Update $data -Today $today).Count | Should -Be 2
    }
    It 'brak historii nie udaje, że jest dobrze' {
        $data = [pscustomobject]@{ LastInstalled = $null; RebootPending = $false }
        (Test-Update -Update $data -Today $today).Status | Should -Be 'unknown'
    }
}

Describe 'Dyski' {
    It 'mało miejsca: <Free> GB z <Size> GB to <Status>' -TestCases @(
        @{ Size = 100; Free = 6; Status = 'urgent' }
        @{ Size = 256; Free = 30; Status = 'warn' }
        @{ Size = 256; Free = 120; Status = 'ok' }
        @{ Size = 4000; Free = 380; Status = 'ok' }
    ) {
        param($Size, $Free, $Status)
        $volume = [pscustomobject]@{ Drive = 'C:'; SizeGB = $Size; FreeGB = $Free; FreePercent = [Math]::Round(100 * $Free / $Size) }
        (Test-DiskSpace -Volumes $volume).Status | Should -Be $Status
    }
    It 'ostrzeżenie dysku i błędy odczytu są pilne' {
        $warning = [pscustomobject]@{ Disks = @([pscustomobject]@{ Name = 'SSD'; Health = 'Warning' }); BadBlocks = 0 }
        $errors = [pscustomobject]@{ Disks = @([pscustomobject]@{ Name = 'SSD'; Health = 'Healthy' }); BadBlocks = 4 }
        (Test-DiskHealth -Health $warning).Status | Should -Be 'urgent'
        (Test-DiskHealth -Health $errors).Status | Should -Be 'urgent'
    }
}

Describe 'Szyfrowanie' {
    It 'stan <State> to <Status>' -TestCases @(
        @{ State = 1; Status = 'ok' }
        @{ State = 2; Status = 'warn' }
        @{ State = 5; Status = 'warn' }
        @{ State = $null; Status = 'unknown' }
    ) {
        param($State, $Status)
        (Test-Encryption -Encryption ([pscustomobject]@{ Drive = 'C:'; State = $State })).Status | Should -Be $Status
    }
}

Describe 'Antywirus' {
    It 'rozpoznaje stan zapisany w productState' {
        $on = ConvertFrom-ProductState -Name 'Defender' -State 397568
        $off = ConvertFrom-ProductState -Name 'Defender' -State 393472
        $old = ConvertFrom-ProductState -Name 'Defender' -State 397584
        $on.Enabled | Should -Be $true
        $on.UpToDate | Should -Be $true
        $off.Enabled | Should -Be $false
        $old.UpToDate | Should -Be $false
    }
    It 'wystarczy jeden działający antywirus' {
        $products = @(
            [pscustomobject]@{ Name = 'Defender'; Enabled = $false; UpToDate = $true }
            [pscustomobject]@{ Name = 'ESET'; Enabled = $true; UpToDate = $true }
        )
        $result = Test-AntivirusProduct -Products $products
        $result.Status | Should -Be 'ok'
        $result.Title | Should -Match 'ESET'
    }
    It 'brak działającego antywirusa jest pilny' {
        (Test-AntivirusProduct -Products @([pscustomobject]@{ Name = 'X'; Enabled = $false; UpToDate = $true })).Status | Should -Be 'urgent'
    }
}

Describe 'Sieć i konta' {
    It 'zdalny pulpit bez NLA jest pilny, z NLA to uwaga' {
        (Test-RemoteAccess -Remote ([pscustomobject]@{ Smb1 = $false; Rdp = $true; Nla = $false })).Status | Should -Be 'urgent'
        (Test-RemoteAccess -Remote ([pscustomobject]@{ Smb1 = $false; Rdp = $true; Nla = $true })).Status | Should -Be 'warn'
    }
    It 'wyłączona zapora podaje nazwę sieci' {
        $profiles = @([pscustomobject]@{ Name = 'Private'; Enabled = $true }, [pscustomobject]@{ Name = 'Public'; Enabled = $false })
        (Test-Firewall -Profiles $profiles).Title | Should -Match 'publiczna'
    }
    It 'praca na koncie administratora i nadmiar administratorów to dwie uwagi' {
        $account = [pscustomobject]@{ Admins = @('a', 'b', 'c', 'd'); CurrentIsAdmin = $true }
        @(Test-Account -Account $account).Count | Should -Be 2
    }
}

Describe 'Gdy czegoś nie da się odczytać' {
    It 'każda ocena zwraca „unknown”, a nie „ok”' {
        $results = @(
            Test-WindowsSupport -Os $null
            Test-Update -Update $null
            Test-DiskSpace -Volumes $null
            Test-DiskHealth -Health $null
            Test-Encryption -Encryption $null
            Test-AntivirusProduct -Products $null
            Test-Firewall -Profiles $null
            Test-Account -Account $null
            Test-RemoteAccess -Remote $null
            Test-Stability -Stability $null
            Test-Backup -Hints $null
        )
        $results.Count | Should -Be 11
        @($results | Where-Object { $_.Status -ne 'unknown' }).Count | Should -Be 0
    }
    It 'błąd odczytu nie przerywa przeglądu' {
        Read-Safely -Name 'test' -Script { throw 'awaria' } | Should -Be $null
    }
}

Describe 'Raport' {
    BeforeAll {
        $info = [pscustomobject]@{ Company = 'Firma <b>'; Computer = 'PC-1'; System = 'Windows 11'; Date = '25.12.2026'; Elevated = $false; Version = '1.0.0' }
        $findings = @(
            ConvertTo-Finding 'A' warn 'Uwaga pierwsza' 'opis' 'w tym miesiącu'
            ConvertTo-Finding 'B' urgent 'Pilne <script>' 'opis' 'od razu'
            ConvertTo-Finding 'C' ok 'Dobrze'
        )
        $html = ConvertTo-ReportHtml -Findings $findings -Info $info
    }
    It 'pilne sprawy są przed uwagami' {
        $html.IndexOf('Pilne &lt;script') | Should -BeLessThan $html.IndexOf('Uwaga pierwsza')
    }
    It 'nazwy i opisy nie wstawią własnego kodu HTML' {
        $html | Should -Not -Match '<script'
        $html | Should -Not -Match 'Firma <b>'
    }
    It 'pomija puste sekcje' {
        $html | Should -Not -Match 'Co trzeba sprawdzić samemu'
    }
}
