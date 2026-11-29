# Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# אבחון רשת מסוננת (docs/he/12-filtered-network-diagnosis.md): הפונקציות של מרכז הבקרה, בלי הממשק.
# הסיווג טהור ונבדק בלי רשת. הבדיקות הלא-חיות של Invoke-NetworkProbe משתמשות רק בכתובות שנכשלות
# מקומית (שם שלא נפתר, ופורט סגור), ולכן אינן תלויות באינטרנט. -Live מוסיף הרצה מול רשת אמיתית,
# שרק מדפיסה מה נמדד ולא קובעת הצלחה.
param(
    [string] $PanelPath = (Join-Path $PSScriptRoot '../../../tools/package/gesher-control-panel.ps1'),
    [switch] $Live
)

$ErrorActionPreference = 'Stop'
$source = [IO.File]::ReadAllText([IO.Path]::GetFullPath($PanelPath))
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
foreach ($name in 'Get-NetworkDiagnosisTargets', 'Get-NetworkFilterName', 'Get-NetworkHostVerdict',
        'Get-NetworkDiagnosisSummary', 'ConvertTo-NetworkHostName', 'Initialize-NetworkProbeType', 'Invoke-NetworkProbe') {
    $definitions = @($ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $false))
    if ($definitions.Count -ne 1) { throw "Expected one production function: $name" }
    . ([scriptblock]::Create($definitions[0].Extent.Text))
}

$script:Checks = 0
function Assert-Net([bool] $value, [string] $message) {
    if (-not $value) { throw $message }
    $script:Checks++
}

function New-Facts([hashtable] $change = @{}) {
    $facts = @{ Host = 'www.google.com'; Connected = $true; ChainTrusted = $true; NameMatches = $true
                IssuerOrg = 'Google Trust Services'; IssuerCn = 'WR2'; HttpCode = 200; HttpVersion = '2' }
    foreach ($key in $change.Keys) { $facts[$key] = $change[$key] }
    return $facts
}
$google = @{ Host = 'www.google.com'; ExpectedIssuer = 'Google Trust Services'; ExpectsHttp2 = $true }
$github = @{ Host = 'github.com'; ExpectedIssuer = $null; ExpectsHttp2 = $true }
$plain = @{ Host = 'example.com'; ExpectedIssuer = $null; ExpectsHttp2 = $false }
$netfreeHe = [string]([char]0x05E0) + [char]0x05D8 + [char]0x05E4 + [char]0x05E8 + [char]0x05D9
$etrogHe = [string]([char]0x05D0) + [char]0x05EA + [char]0x05E8 + [char]0x05D5 + [char]0x05D2

# שם הספק לפי הטקסט של המנפיק.
foreach ($case in @(
        @('NetFree CA', 'NetFree'), @('netfree', 'NetFree'), @('Net-Free Ltd', 'NetFree'), @('NET FREE', 'NetFree'),
        @("O=$netfreeHe", 'NetFree'), @('Etrog Filtering', 'Etrog'), @('ETROG', 'Etrog'), @("$etrogHe בע`"מ", 'Etrog'),
        @('Google Trust Services WR2', $null), @('DigiCert Global G2', $null), @('', $null), @('   ', $null))) {
    $name = Get-NetworkFilterName $case[0]
    Assert-Net ($name -eq $case[1]) "filter name of '$($case[0])': expected '$($case[1])', got '$name'"
}
Assert-Net ($null -eq (Get-NetworkFilterName $null)) 'filter name of null'

# פסקי דין, לפי סדר החומרה: untrusted, blocked, inspected, no-http2.
$verdicts = @(
    @{ Name = 'healthy'; Facts = @{}; Target = $google; Code = 'ok'; Findings = @(); Notes = @(); Filter = $null },
    @{ Name = 'unreachable'; Facts = @{ Connected = $false }; Target = $google; Code = 'unreachable'; Findings = @('unreachable'); Notes = @(); Filter = $null },
    @{ Name = 'chain not trusted'; Facts = @{ ChainTrusted = $false }; Target = $google; Code = 'untrusted'; Findings = @('untrusted'); Notes = @(); Filter = $null },
    @{ Name = 'name mismatch'; Facts = @{ NameMatches = $false }; Target = $google; Code = 'untrusted'; Findings = @('untrusted'); Notes = @(); Filter = $null },
    @{ Name = 'trust not checked is not untrusted'; Facts = @{ ChainTrusted = $null; NameMatches = $null }; Target = $google; Code = 'ok'; Findings = @(); Notes = @('trust-unchecked'); Filter = $null },
    @{ Name = 'one trust fact missing is still not checked'; Facts = @{ ChainTrusted = $true; NameMatches = $null }; Target = $google; Code = 'ok'; Findings = @(); Notes = @('trust-unchecked'); Filter = $null },
    @{ Name = 'a known false wins over a missing fact'; Facts = @{ ChainTrusted = $false; NameMatches = $null }; Target = $google; Code = 'untrusted'; Findings = @('untrusted'); Notes = @(); Filter = $null },
    @{ Name = '418'; Facts = @{ HttpCode = 418 }; Target = $google; Code = 'blocked'; Findings = @('blocked'); Notes = @(); Filter = $null },
    @{ Name = 'other 4xx is not a block'; Facts = @{ HttpCode = 403 }; Target = $google; Code = 'ok'; Findings = @(); Notes = @(); Filter = $null },
    @{ Name = 'inspected by NetFree'; Facts = @{ IssuerOrg = 'NetFree'; IssuerCn = 'NetFree CA' }; Target = $google; Code = 'inspected'; Findings = @('inspected'); Notes = @(); Filter = 'NetFree' },
    @{ Name = 'inspected by Etrog'; Facts = @{ IssuerOrg = 'Etrog Ltd'; IssuerCn = 'Etrog Root' }; Target = $google; Code = 'inspected'; Findings = @('inspected'); Notes = @(); Filter = 'Etrog' },
    @{ Name = 'inspected, Hebrew name'; Facts = @{ IssuerOrg = $netfreeHe; IssuerCn = '' }; Target = $google; Code = 'inspected'; Findings = @('inspected'); Notes = @(); Filter = 'NetFree' },
    @{ Name = 'unknown issuer on a google host'; Facts = @{ IssuerOrg = 'Acme Inspection'; IssuerCn = 'Acme CA' }; Target = $google; Code = 'inspected'; Findings = @('inspected'); Notes = @(); Filter = $null },
    @{ Name = 'known filter on a host without expected issuer'; Facts = @{ IssuerOrg = 'NetFree'; IssuerCn = 'NetFree CA' }; Target = $github; Code = 'inspected'; Findings = @('inspected'); Notes = @(); Filter = 'NetFree' },
    @{ Name = 'unknown issuer on a host without expected issuer'; Facts = @{ IssuerOrg = 'DigiCert'; IssuerCn = 'DigiCert G2' }; Target = $github; Code = 'ok'; Findings = @(); Notes = @(); Filter = $null },
    @{ Name = 'http 1.1 from a host that supports h2'; Facts = @{ HttpVersion = '1.1' }; Target = $google; Code = 'no-http2'; Findings = @('no-http2'); Notes = @(); Filter = $null },
    @{ Name = 'http 1.0'; Facts = @{ HttpVersion = '1.0' }; Target = $google; Code = 'no-http2'; Findings = @('no-http2'); Notes = @(); Filter = $null },
    @{ Name = 'http 3 is fine'; Facts = @{ HttpVersion = '3' }; Target = $google; Code = 'ok'; Findings = @(); Notes = @(); Filter = $null },
    @{ Name = 'http version not checked'; Facts = @{ HttpVersion = $null }; Target = $google; Code = 'ok'; Findings = @(); Notes = @('http-version-unchecked'); Filter = $null },
    @{ Name = 'http 1.1 where h2 is not expected'; Facts = @{ HttpVersion = '1.1' }; Target = $plain; Code = 'ok'; Findings = @(); Notes = @(); Filter = $null },
    @{ Name = 'issuer not read'; Facts = @{ IssuerOrg = $null; IssuerCn = $null }; Target = $google; Code = 'ok'; Findings = @(); Notes = @('issuer-unknown'); Filter = $null },
    @{ Name = 'notes keep their order'; Facts = @{ ChainTrusted = $null; NameMatches = $null; IssuerOrg = $null; IssuerCn = $null; HttpVersion = $null }; Target = $google
       Code = 'ok'; Findings = @(); Notes = @('trust-unchecked', 'issuer-unknown', 'http-version-unchecked'); Filter = $null },
    # הסדר: untrusted לפני blocked לפני inspected לפני no-http2, וכל הממצאים נשמרים.
    @{ Name = 'order: untrusted first'; Facts = @{ ChainTrusted = $false; HttpCode = 418; IssuerOrg = 'NetFree'; HttpVersion = '1.1' }; Target = $google
       Code = 'untrusted'; Findings = @('untrusted', 'blocked', 'inspected', 'no-http2'); Notes = @(); Filter = 'NetFree' },
    @{ Name = 'order: blocked before inspected'; Facts = @{ HttpCode = 418; IssuerOrg = 'NetFree'; HttpVersion = '1.1' }; Target = $google
       Code = 'blocked'; Findings = @('blocked', 'inspected', 'no-http2'); Notes = @(); Filter = 'NetFree' },
    @{ Name = 'order: inspected before no-http2'; Facts = @{ IssuerOrg = 'NetFree'; HttpVersion = '1.1' }; Target = $google
       Code = 'inspected'; Findings = @('inspected', 'no-http2'); Notes = @(); Filter = 'NetFree' }
)
foreach ($case in $verdicts) {
    $verdict = Get-NetworkHostVerdict (New-Facts $case.Facts) $case.Target
    Assert-Net ($verdict.Code -eq $case.Code) "$($case.Name): code '$($verdict.Code)', expected '$($case.Code)'"
    Assert-Net ((@($verdict.Findings) -join ',') -eq ($case.Findings -join ',')) "$($case.Name): findings '$(@($verdict.Findings) -join ',')'"
    Assert-Net ((@($verdict.Notes) -join ',') -eq ($case.Notes -join ',')) "$($case.Name): notes '$(@($verdict.Notes) -join ',')'"
    Assert-Net ($verdict.Filter -eq $case.Filter) "$($case.Name): filter '$($verdict.Filter)', expected '$($case.Filter)'"
}
# כתובת שלא התחברה: שם הספק לא מנוחש מנתונים שלא התקבלו.
$offline = Get-NetworkHostVerdict (New-Facts @{ Connected = $false; IssuerOrg = $null; IssuerCn = $null }) $google
Assert-Net ($offline.Code -eq 'unreachable' -and $null -eq $offline.Filter) 'unreachable host has no filter name'

# סיכום.
function New-Result([string] $hostName, [string] $code, [string] $filter = $null) {
    return @{ Host = $hostName; Verdict = @{ Code = $code; Findings = @($code); Filter = $filter; Notes = @() } }
}
$allOk = Get-NetworkDiagnosisSummary @((New-Result 'a.com' 'ok'), (New-Result 'b.com' 'ok'))
Assert-Net ($allOk.Overall -eq 'ok' -and $allOk.ProblemHosts.Count -eq 0 -and $null -eq $allOk.Filter) 'summary: all ok'
$offlineSummary = Get-NetworkDiagnosisSummary @((New-Result 'a.com' 'unreachable'), (New-Result 'b.com' 'unreachable'))
Assert-Net ($offlineSummary.Overall -eq 'offline' -and $offlineSummary.ProblemHosts.Count -eq 2) 'summary: nothing reached means offline'
$mixed = Get-NetworkDiagnosisSummary @((New-Result 'a.com' 'ok'), (New-Result 'b.com' 'inspected' 'NetFree'),
    (New-Result 'c.com' 'unreachable'), (New-Result 'd.com' 'no-http2'))
Assert-Net ($mixed.Overall -eq 'problems') 'summary: a finding is a problem'
Assert-Net ((@($mixed.ProblemHosts) -join ',') -eq 'b.com,c.com,d.com') "summary: problem hosts '$(@($mixed.ProblemHosts) -join ',')'"
Assert-Net ($mixed.Filter -eq 'NetFree') 'summary: the first recognized filter name'
$noResults = Get-NetworkDiagnosisSummary @()
Assert-Net ($noResults.Overall -eq 'ok' -and $noResults.ProblemHosts.Count -eq 0) 'summary: no results is not offline'
$oneReached = Get-NetworkDiagnosisSummary @((New-Result 'a.com' 'ok'), (New-Result 'b.com' 'unreachable'))
Assert-Net ($oneReached.Overall -eq 'problems' -and $oneReached.ProblemHosts.Count -eq 1) 'summary: one unreachable among reached hosts is a problem, not offline'

# כתובות שהמשתמש מזין.
foreach ($case in @(
        @('play.googleapis.com', 'play.googleapis.com'), @(' Play.GoogleAPIs.com ', 'play.googleapis.com'),
        @('https://Play.Googleapis.com/path?x=1', 'play.googleapis.com'), @('http://example.co.il/a#b', 'example.co.il'),
        @('a-b.example.com', 'a-b.example.com'), @('EXAMPLE.CO.IL', 'example.co.il'),
        @('localhost', $null), @('1.2.3.4', $null), @('example.com:8080', $null), @('a b.com', $null),
        @('', $null), @('   ', $null), @('-a.example.com', $null), @('a-.example.com', $null),
        @('exa_mple.com', $null), @('.com', $null), @('example.', $null), @('http://', $null),
        @(('a' * 64) + '.com', $null), @("user@example.com", $null))) {
    $result = ConvertTo-NetworkHostName $case[0]
    Assert-Net ($result -eq $case[1]) "host name '$($case[0])': expected '$($case[1])', got '$result'"
}
Assert-Net ($null -eq (ConvertTo-NetworkHostName $null)) 'host name null'

# כתובות ברירת המחדל.
$targets = @(Get-NetworkDiagnosisTargets)
Assert-Net ($targets.Count -ge 4) 'default targets exist'
Assert-Net ((@($targets | ForEach-Object { $_.Host } | Select-Object -Unique)).Count -eq $targets.Count) 'default targets are unique'
foreach ($target in $targets) {
    Assert-Net ($target.Host -eq (ConvertTo-NetworkHostName $target.Host)) "default target is a valid host name: $($target.Host)"
    Assert-Net ($target.ContainsKey('ExpectedIssuer') -and $target.ContainsKey('ExpectsHttp2')) "default target has both fields: $($target.Host)"
    if ($target.Host -like '*google*' -or $target.Host -like '*googleapis*') {
        Assert-Net ($target.ExpectedIssuer -eq 'Google Trust Services') "google target expects its issuer: $($target.Host)"
    }
}

# הבדיקה החיה בכשל, בלי תלות באינטרנט: שם שלא נפתר (.invalid שמור ל-DNS), ופורט סגור מקומי.
$unresolved = Invoke-NetworkProbe 'no-such-host.invalid' 4000
Assert-Net ($unresolved -is [hashtable] -and $unresolved.Host -eq 'no-such-host.invalid') 'probe returns the facts for the host'
Assert-Net (-not $unresolved.Connected -and $unresolved.Error) "probe of an unresolved name fails with an error: $($unresolved.Error)"
Assert-Net ($null -eq $unresolved.HttpCode -and $null -eq $unresolved.HttpVersion) 'a failed probe has no HTTP facts'
Assert-Net ($null -eq $unresolved.ChainTrusted -and $null -eq $unresolved.NameMatches) 'a failed probe has no trust facts'
$refused = Invoke-NetworkProbe '127.0.0.1' 4000
Assert-Net (-not $refused.Connected -and $refused.Error) "probe of a closed local port fails with an error: $($refused.Error)"
$verdict = Get-NetworkHostVerdict $unresolved $google
Assert-Net ($verdict.Code -eq 'unreachable') 'an unresolved name is classified as unreachable'

if ($Live) {
    Write-Host 'LIVE: מדידה מול רשת אמיתית, להדפסה בלבד'
    $results = @()
    foreach ($target in (Get-NetworkDiagnosisTargets)) {
        $facts = Invoke-NetworkProbe $target.Host 10000
        $verdict = Get-NetworkHostVerdict $facts $target
        Write-Host ("LIVE {0}: connected={1} error='{2}' issuer='{3} / {4}' trusted={5} name={6} http={7} version={8} => {9} [{10}] notes={11}" -f
            $target.Host, $facts.Connected, $facts.Error, $facts.IssuerOrg, $facts.IssuerCn, $facts.ChainTrusted, $facts.NameMatches,
            $facts.HttpCode, $facts.HttpVersion, $verdict.Code, ($verdict.Findings -join ','), ($verdict.Notes -join ','))
        if ($facts.Debug) {
            Write-Host ("LIVE   raw: policyErrors={0} hadCertificate={1} protocol={2} subject='{3}' issuer='{4}'" -f
                $facts.Debug.PolicyErrors, $facts.Debug.HadCertificate, $facts.Debug.Protocol, $facts.Debug.Subject, $facts.Debug.Issuer)
        }
        $results += @{ Host = $target.Host; Verdict = $verdict }
    }
    $summary = Get-NetworkDiagnosisSummary $results
    Write-Host ("LIVE summary: overall={0} problems={1} filter={2}" -f $summary.Overall, ($summary.ProblemHosts -join ','), $summary.Filter)
}
Write-Host "network diagnosis: $($script:Checks) checks, 0 failures"
