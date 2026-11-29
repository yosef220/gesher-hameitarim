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
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
. (Join-Path $repo 'tools/package/gesher-ui.ps1')
$source = [IO.File]::ReadAllText([IO.Path]::GetFullPath($PanelPath))
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
foreach ($name in 'Get-NetworkDiagnosisTargets', 'Get-NetworkFilterName', 'Get-NetworkHostVerdict',
        'Get-NetworkDiagnosisSummary', 'ConvertTo-NetworkHostName', 'Initialize-NetworkProbeType', 'ConvertTo-NetworkFacts',
        'Invoke-NetworkProbe', 'Start-NetworkCheck', 'Complete-NetworkCheck', 'Get-NetworkCheckReport',
        'Show-NetworkCheckReport', 'Invoke-NetworkCheck') {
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

# אצווה ברקע על כתובות שנכשלות מקומית (שם שלא נפתר, ופורט סגור): נגמרת, ומסווגת כלא-מגיעה, בלי אינטרנט.
$offlineTargets = @(
    @{ Host = 'no-such-host.invalid'; ExpectedIssuer = $null; ExpectsHttp2 = $false },
    @{ Host = '127.0.0.1'; ExpectedIssuer = $null; ExpectsHttp2 = $false })
$batch = Start-NetworkCheck $offlineTargets 3000
$deadline = [DateTime]::UtcNow.AddSeconds(30)
while (-not $batch.Done -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
Assert-Net $batch.Done 'the background batch finishes'
Assert-Net ($batch.Count -eq 2) 'the batch knows how many hosts it runs'
$batchResults = @(Complete-NetworkCheck $batch $offlineTargets)
Assert-Net ($batchResults.Count -eq 2) 'one result per host'
foreach ($result in $batchResults) {
    Assert-Net ($result.Verdict.Code -eq 'unreachable') "batch: $($result.Host) is unreachable, got $($result.Verdict.Code)"
    Assert-Net (-not [string]::IsNullOrEmpty($result.Facts.Error)) "batch: $($result.Host) keeps its error"
}
# אצווה שלא הסתיימה: כתובת בלי תוצאה נחשבת שלא הגיעה, בלי חריגה.
$unfinished = [Gesher.NetworkProbeBatch]::new([string[]]@('a.example.invalid'), 3000)
$early = @(Complete-NetworkCheck $unfinished @(@{ Host = 'a.example.invalid'; ExpectedIssuer = $null; ExpectsHttp2 = $false }))
Assert-Net ($early.Count -eq 1 -and $early[0].Verdict.Code -eq 'unreachable') 'a host with no result yet is unreachable, not an error'

# טקסטי התוצאה, בעברית ובאנגלית. טהור: תלוי רק בתוצאות.
function New-Item2([string] $hostName, [string] $code, [string[]] $findings = @(), [string] $filter = $null, [string[]] $notes = @()) {
    return @{ Host = $hostName; Verdict = @{ Code = $code; Findings = $findings; Filter = $filter; Notes = $notes } }
}
foreach ($language in 'he', 'en') {
    $script:GesherUiLanguage = $language
    $okReport = Get-NetworkCheckReport @((New-Item2 'a.com' 'ok'), (New-Item2 'b.com' 'ok'))
    Assert-Net ($okReport.Overall -eq 'ok' -and $okReport.Message -eq (Get-GesherText 'cp_net_ok')) "[$language] all ok: message"
    Assert-Net ($null -eq $okReport.Request -and $null -eq $okReport.Detail -and $okReport.Hosts.Count -eq 0) "[$language] all ok: nothing to copy"

    $partial = Get-NetworkCheckReport @((New-Item2 'a.com' 'ok' @() $null @('http-version-unchecked')), (New-Item2 'b.com' 'ok' @() $null @('trust-unchecked', 'issuer-unknown')))
    $expectedPartial = Get-GesherText 'cp_net_ok_partial' @(((Get-GesherText 'cp_net_unchecked_trust'), (Get-GesherText 'cp_net_unchecked_issuer'), (Get-GesherText 'cp_net_unchecked_http')) -join ', ')
    Assert-Net ($partial.Message -eq $expectedPartial) "[$language] ok with unchecked parts lists each once, in a fixed order"

    $offlineReport = Get-NetworkCheckReport @((New-Item2 'a.com' 'unreachable' @('unreachable')), (New-Item2 'b.com' 'unreachable' @('unreachable')))
    Assert-Net ($offlineReport.Overall -eq 'offline' -and $offlineReport.Message -eq (Get-GesherText 'cp_net_offline')) "[$language] offline"
    Assert-Net ($null -eq $offlineReport.Request) "[$language] offline: no request to copy"

    $problems = Get-NetworkCheckReport @(
        (New-Item2 'ok.com' 'ok'),
        (New-Item2 'p.com' 'inspected' @('inspected', 'no-http2') 'NetFree'),
        (New-Item2 'q.com' 'blocked' @('blocked')),
        (New-Item2 'r.com' 'unreachable' @('unreachable')))
    Assert-Net ($problems.Overall -eq 'problems' -and $problems.Title -eq (Get-GesherText 'cp_net_problem_title')) "[$language] problems: title"
    $netfree = Get-GesherText 'cp_net_filter_netfree'
    foreach ($line in @((Get-GesherText 'cp_net_blocked'), (Get-GesherText 'cp_net_inspected_by' @($netfree)), (Get-GesherText 'cp_net_no_http2'), (Get-GesherText 'cp_net_unreachable'))) {
        Assert-Net ($problems.Message.Contains($line)) "[$language] problems: line '$line'"
    }
    Assert-Net (-not $problems.Message.Contains((Get-GesherText 'cp_net_untrusted'))) "[$language] problems: no line for a finding that is absent"
    Assert-Net ($problems.Message.EndsWith((Get-GesherText 'cp_net_estimate') + ' ' + (Get-GesherText 'cp_net_what_next'))) "[$language] problems: says it is an estimate and what to do next"
    $order = @((Get-GesherText 'cp_net_blocked'), (Get-GesherText 'cp_net_inspected_by' @($netfree)),
        (Get-GesherText 'cp_net_no_http2'), (Get-GesherText 'cp_net_unreachable')) | ForEach-Object { $problems.Message.IndexOf($_) }
    Assert-Net ((@($order) -join ',') -eq ((@($order) | Sort-Object) -join ',')) "[$language] problems: lines follow the severity order"
    Assert-Net ($problems.Detail -eq "p.com`nq.com`nr.com") "[$language] problems: details list only the hosts with a finding"
    Assert-Net ($problems.Request -eq (Get-GesherText 'cp_net_request' @("p.com`nq.com`nr.com"))) "[$language] problems: request lists the same hosts"
    Assert-Net (-not $problems.Request.Contains('ok.com')) "[$language] problems: request leaves out hosts that work"
    foreach ($text in $problems.Message, $problems.Detail, $problems.Request) {
        Assert-Net (-not ($text -match '\{\d+\}')) "[$language] problems: no unfilled placeholder"
    }

    $unnamed = Get-NetworkCheckReport @((New-Item2 'p.com' 'inspected' @('inspected')))
    Assert-Net ($unnamed.Message.Contains((Get-GesherText 'cp_net_inspected')) -and -not $unnamed.Message.Contains($netfree)) "[$language] inspection without a known provider names none"
    $etrog = Get-NetworkCheckReport @((New-Item2 'p.com' 'inspected' @('inspected') 'Etrog'))
    Assert-Net ($etrog.Message.Contains((Get-GesherText 'cp_net_filter_etrog'))) "[$language] a known provider is named"
    $untrusted = Get-NetworkCheckReport @((New-Item2 'p.com' 'untrusted' @('untrusted')))
    Assert-Net ($untrusted.Message.StartsWith((Get-GesherText 'cp_net_untrusted'))) "[$language] untrusted line comes first"
    Assert-Net (-not $problems.Message.Contains('{0}') -and -not $problems.Message.Contains([string][char]0x2022)) "[$language] findings are paragraphs, with no bullets or placeholders"
    Assert-Net ($problems.Message.Contains("`n`n")) "[$language] findings are separated by a blank line"
}
$script:GesherUiLanguage = 'en'

# הזרימה של הממשק (Invoke-NetworkCheck ו-Show-NetworkCheckReport), בלי חלון אמיתי: הדיאלוגים, המצב העסוק,
# הבדיקה ושורת המצב מוחלפים בפונקציות שרושמות מה נקרא, וטיימר ה-Dispatcher של הזרימה רץ באמת.
# זה בודק את ההיגיון, ולא לחיצה על כפתור אמיתי או דיאלוג WPF אמיתי.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$script:Calls = New-Object System.Collections.ArrayList
$script:Answers = New-Object System.Collections.Queue
$script:Shown = @{}
$script:IsBusy = $false
$script:NetworkCheck = $null
$script:FakeResults = @()
$script:StartFails = $false
$statusMessage = [pscustomobject]@{ Text = '' }
function Set-Busy([bool] $busy, [string] $msg = '') { $script:IsBusy = $busy; [void]$script:Calls.Add("busy:$busy") ; $script:BusyMessage = $msg }
function Write-PanelLog([string] $message) { [void]$script:Calls.Add("log") }
function Show-ModernConfirmDialog {
    param([string] $Title, [string] $Message, [string] $Detail = $null, [string] $ConfirmText = '', [string] $CancelText = '', [switch] $IsWarning)
    [void]$script:Calls.Add('confirm')
    $script:Shown = @{ Kind = 'confirm'; Title = $Title; Message = $Message; Detail = $Detail; ConfirmText = $ConfirmText; CancelText = $CancelText; Warning = [bool]$IsWarning }
    $script:AllShown.Add($script:Shown) | Out-Null
    return [bool]$script:Answers.Dequeue()
}
function Show-ModernMessageDialog {
    param([string] $Title, [string] $Message, [bool] $IsError = $false)
    [void]$script:Calls.Add('message')
    $script:Shown = @{ Kind = 'message'; Title = $Title; Message = $Message; IsError = $IsError }
    $script:AllShown.Add($script:Shown) | Out-Null
}
function Start-NetworkCheck($targets, [int] $timeoutMs = 8000) {
    [void]$script:Calls.Add('start')
    if ($script:StartFails) { throw 'probe type missing' }
    return [pscustomobject]@{ Done = $true }
}
function Complete-NetworkCheck($batch, $targets) { return $script:FakeResults }
function Wait-Ui([int] $milliseconds) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds($milliseconds)
    $timer.Add_Tick({ $timer.Stop(); $frame.Continue = $false }.GetNewClosure())
    $timer.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
function Reset-Flow([bool[]] $answers) {
    $script:Calls.Clear(); $script:Answers.Clear(); $script:AllShown = New-Object System.Collections.ArrayList
    foreach ($answer in $answers) { $script:Answers.Enqueue($answer) }
    $script:IsBusy = $false; $script:NetworkCheck = $null; $script:StartFails = $false; $script:BusyMessage = $null
    $statusMessage.Text = 'untouched'
}
function Read-Calls { return (@($script:Calls) -join ',') }
$script:GesherUiLanguage = 'he'
$okResults = @((New-Item2 'a.com' 'ok'), (New-Item2 'b.com' 'ok'))
$problemResults = @((New-Item2 'p.com' 'inspected' @('inspected') 'NetFree'), (New-Item2 'q.com' 'ok'))

# ביטול באישור: שום בדיקה לא מתחילה והמצב לא נהיה עסוק.
Reset-Flow @($false)
Invoke-NetworkCheck
Assert-Net ((Read-Calls) -eq 'confirm') "flow: cancelling the confirmation does nothing else ($(Read-Calls))"
Assert-Net (-not $script:IsBusy -and $null -eq $script:NetworkCheck) 'flow: cancel leaves the panel idle'
Assert-Net ($script:AllShown[0].Title -eq (Get-GesherText 'cp_net_title') -and $script:AllShown[0].Message -eq (Get-GesherText 'cp_net_intro')) 'flow: the confirmation explains the check'
Assert-Net ($script:AllShown[0].ConfirmText -eq (Get-GesherText 'cp_net_run') -and $script:AllShown[0].CancelText -eq (Get-GesherText 'cp_update_cancel')) 'flow: the confirmation buttons are Run and Cancel'
$expectedHosts = (@(Get-NetworkDiagnosisTargets) | ForEach-Object { $_.Host }) -join "`n"
Assert-Net ($script:AllShown[0].Detail -eq $expectedHosts) 'flow: the confirmation lists every address that will be contacted'

# הרצה, תוצאה תקינה: עסוק, בדיקה, ואז לא עסוק והודעה אחת.
Reset-Flow @($true)
$script:FakeResults = $okResults
Invoke-NetworkCheck
Assert-Net ($script:IsBusy -and $script:BusyMessage -eq (Get-GesherText 'cp_net_running')) 'flow: running shows the busy state with its message'
Assert-Net ($null -ne $script:NetworkCheck) 'flow: a check in progress is remembered'
Wait-Ui 1200
Assert-Net ((Read-Calls) -eq 'confirm,busy:True,start,busy:False,message') "flow: ok result is confirm, busy, start, idle, one message ($(Read-Calls))"
Assert-Net ($script:Shown.Message -eq (Get-GesherText 'cp_net_ok') -and -not $script:Shown.IsError) 'flow: ok message'
Assert-Net (-not $script:IsBusy -and $null -eq $script:NetworkCheck) 'flow: the panel is idle and the check forgotten after the result'

# בעיה והעתקה: הנוסח בלוח ושורת המצב.
Reset-Flow @($true, $true)
$script:FakeResults = $problemResults
Invoke-NetworkCheck
Wait-Ui 1200
Assert-Net ((Read-Calls) -eq 'confirm,busy:True,start,busy:False,confirm') "flow: problem result asks to copy ($(Read-Calls))"
$problemShown = $script:AllShown[1]
$expectedReport = Get-NetworkCheckReport $problemResults
Assert-Net ($problemShown.Title -eq $expectedReport.Title -and $problemShown.Message -eq $expectedReport.Message -and $problemShown.Detail -eq $expectedReport.Detail) 'flow: the problem dialog shows the report'
Assert-Net ($problemShown.ConfirmText -eq (Get-GesherText 'cp_net_copy') -and $problemShown.CancelText -eq (Get-GesherText 'cp_net_close') -and $problemShown.Warning) 'flow: the problem dialog offers copy and close'
Assert-Net ($statusMessage.Text -eq (Get-GesherText 'cp_net_copied')) "flow: copying says so in the status line ($($statusMessage.Text))"
$clipboard = $null
foreach ($attempt in 1..5) { try { $clipboard = [System.Windows.Clipboard]::GetText(); break } catch { Start-Sleep -Milliseconds 200 } }
Assert-Net ($clipboard -eq $expectedReport.Request) 'flow: the request text is on the clipboard'

# בעיה בלי העתקה: הלוח ושורת המצב לא נוגעים.
[System.Windows.Clipboard]::SetText('before')
Reset-Flow @($true, $false)
$script:FakeResults = $problemResults
Invoke-NetworkCheck
Wait-Ui 1200
Assert-Net ($statusMessage.Text -eq 'untouched') 'flow: closing without copying leaves the status line alone'
Assert-Net ([System.Windows.Clipboard]::GetText() -eq 'before') 'flow: closing without copying leaves the clipboard alone'

# הבדיקה נכשלת כבר בהתחלה: לא נשאר עסוק, והודעת שגיאה.
Reset-Flow @($true)
$script:StartFails = $true
Invoke-NetworkCheck
Assert-Net ((Read-Calls) -eq 'confirm,busy:True,start,busy:False,log,message') "flow: a failure to start ends busy and tells the user ($(Read-Calls))"
Assert-Net ($script:Shown.IsError -and $script:Shown.Message -eq (Get-GesherText 'cp_net_failed' @('probe type missing'))) 'flow: the failure message carries the reason'
Assert-Net ($null -eq $script:NetworkCheck -and -not $script:IsBusy) 'flow: a failed start leaves nothing behind'

# מוגן מפני הפעלה כפולה: כשהמרכז עסוק, או בדיקה כבר רצה, לא קורה כלום.
Reset-Flow @($true)
$script:IsBusy = $true
Invoke-NetworkCheck
Assert-Net ((Read-Calls) -eq '') 'flow: nothing happens while the panel is busy'
Reset-Flow @($true)
$script:NetworkCheck = @{ Running = $true }
Invoke-NetworkCheck
Assert-Net ((Read-Calls) -eq '') 'flow: a second check does not start over a running one'

# דוח כשאין חיבור: הודעה אחת בלי בקשה, ללא כפתור העתקה.
Reset-Flow @($true)
$script:FakeResults = @((New-Item2 'a.com' 'unreachable' @('unreachable')), (New-Item2 'b.com' 'unreachable' @('unreachable')))
Invoke-NetworkCheck
Wait-Ui 1200
Assert-Net ((Read-Calls) -eq 'confirm,busy:True,start,busy:False,message' -and $script:Shown.Message -eq (Get-GesherText 'cp_net_offline')) 'flow: offline is one message'
$script:GesherUiLanguage = 'en'

# החיווט: הכפתור קיים ב-XAML של הלוח בשם שהסקריפט מחפש (פעם אחת), הטקסטים שלו קיימים בקטלוג, והסקריפט מחבר
# אותו ל-Invoke-NetworkCheck. זה בודק את החוזה בין ה-XAML לסקריפט, לא לחיצה אמיתית.
$dashboardPath = Join-Path $repo 'tools/package/gesher-panel-dashboard.xaml'
[xml] $dashboard = [IO.File]::ReadAllText($dashboardPath)
$xamlNamespaces = New-Object System.Xml.XmlNamespaceManager($dashboard.NameTable)
$xamlNamespaces.AddNamespace('p', 'http://schemas.microsoft.com/winfx/2006/xaml/presentation')
$networkButtons = @($dashboard.SelectNodes("//p:Button[@Name='BtnNetworkCheck']", $xamlNamespaces))
Assert-Net ($networkButtons.Count -eq 1) 'wiring: the dashboard has exactly one network check button'
Assert-Net ($networkButtons[0].GetAttribute('Content') -eq '{DynamicResource Text_cp_btn_net_check}') 'wiring: the button label is the catalog text'
Assert-Net ($networkButtons[0].GetAttribute('ToolTip') -eq '{DynamicResource Text_cp_net_check_tip}') 'wiring: the button tooltip is the catalog text'
foreach ($key in 'cp_btn_net_check', 'cp_net_check_tip') {
    foreach ($language in 'he', 'en') {
        $script:GesherUiLanguage = $language
        Assert-Net ((Get-GesherText $key) -ne $key -and (Get-GesherText $key).Length -gt 0) "wiring: $key exists in $language"
    }
}
$script:GesherUiLanguage = 'en'
Assert-Net ($source -match '\$btnNetworkCheck\s*=\s*\$window\.FindName\(''BtnNetworkCheck''\)') 'wiring: the panel looks the button up by its name'
Assert-Net ($source -match '\$btnNetworkCheck\.Add_Click\(\{\s*Invoke-NetworkCheck\s*\}\)') 'wiring: clicking the button runs Invoke-NetworkCheck'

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
