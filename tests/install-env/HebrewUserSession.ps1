# Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
param(
    [Parameter(Mandatory = $true)][string] $InstallerPath,
    [Parameter(Mandatory = $true)][string] $OutDir,
    # שמות החבילות מ-tests/e2e/apps.json, מופרדים בפסיק (הכל עובר כמחרוזת אחת בשורת הפקודה).
    [Parameter(Mandatory = $true)][string] $Apps,
    [Parameter(Mandatory = $true)][ValidateSet('on', 'off', 'any')][string] $ShortNames,
    # אפליקציה נוספת מ-apps.json שמותקנת מקובץ בשם עברי בתיקיית ההורדות. ריק: בלי הבדיקה הזאת.
    [string] $DownloadsApp = '',
    [string] $PathFile = ''
)

# גשר המיתרים: הסשן של המשתמש שנוצר ב-HebrewUserChecks.ps1. רץ בשם המשתמש הזה, עם הסביבה
# שנבנתה מהפרופיל שלו.
#
#   1. בודק את הסביבה: מי אני, ושהנתיבים שלי (פרופיל, AppData, ‏TEMP ותפריט התחל) הם מה שהבדיקה
#      צריכה. אצל משתמש בשם עברי הם בעברית. כשהסביבה לא כזאת, הסשן עוצר עם קוד 2, ולא בודק את גשר.
#      לאבחון נרשם גם אם tmpfile() של ה-CRT עובד בתיקייה הזמנית של המשתמש.
#   2. מריץ את tests/e2e/run-e2e.ps1 על האפליקציות שהתבקשו: התקנה של המתקין, התקנה של כל
#      אפליקציה, הפעלה עד הפריים הראשון, קלט, סגירה, ההפעלה דרך הקישור לקובצי ‎.apk ודרך הקיצור
#      בתפריט התחל. כל קיצור ב-"Gesher Apps" נקרא כאן בשתי דרכים: דרך Shell.Application, כמו ה-e2e,
#      ודרך WScript.Shell, שה-e2e קרא בו קודם.
#   3. מתקין אפליקציה נוספת מקובץ בשם עברי בתיקיית ההורדות (Downloads\אפליקציה מהאינטרנט.apk),
#      כמו משתמש שמוריד APK מהדפדפן.
#   4. בודק את מה ש-#355 שבר: ש-dex2oat רץ על כל אפליקציה וכתב base.vdex בתיקיית הקוד שלה, תחת
#      הפרופיל, ושאין בלוגים "dex2oat failed", מלבד ביטול של עבודה ברקע (קוד -3). רושם את הנתיבים
#      שגשר העביר ל-dex2oat ול-profman, מ-dexopt.log: נתיב ASCII דרך השם הקצר, או הנתיב בעברית.
#      ‏profman ממזג פרופילים רק כשהמכשיר פנוי ויש פרופיל חדש. כל תוצאה של מיזוג שנמצאה בלוגים
#      נבדקת. מיזוג שהתוצאה שלו לא נמצאה, או שבוטל ברקע, נרשם ולא נבדק, וכך גם כשלא היה מיזוג.
#      ייבוא של פרופיל ענן (base.dm) בזמן ההתקנה נבדק לפי התוצאה שלו, כשיש כזה.
#   5. כשהמכשיר לא עלה ו-tmpfile() נכשל: ניסיון נוסף עם TEMP ו-TMP בנתיב ASCII, כדי לדעת אם זה
#      מה שעוצר את המכשיר. התוצאה נרשמת לאבחון, ולא מבטלת את הכשל.
#
# הכל נכתב ל-session.log ול-report.json בתיקיית התוצאות. קוד יציאה: 0 הצליח, 1 כשל של גשר,
# 2 כשל של הסביבה או של הבדיקה עצמה.

$ErrorActionPreference = 'Stop'
$null = [IO.Directory]::CreateDirectory($OutDir)
$log = Join-Path $OutDir 'session.log'
$reportPath = Join-Path $OutDir 'report.json'
$script:Lines = [Collections.Generic.List[string]]::new()
$script:Report = [ordered]@{ lines = $script:Lines }

function Write-Session([string] $Line) {
    Add-Content -LiteralPath $log -Value ((Get-Date).ToString('HH:mm:ss') + ' ' + $Line) -Encoding utf8
}
# שורה של סיכום: גם בלוג, וגם ברשימה שהסקריפט שמריץ מעביר לסיכום של הריצה ב-CI.
function Add-Result([string] $Line) {
    Write-Session $Line
    $script:Lines.Add($Line)
}
function Save-Report {
    $json = $script:Report | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($reportPath, $json, [Text.UTF8Encoding]::new($false))
}
function Test-NonAscii([string] $Text) { return [bool]($Text -match '[^\x00-\x7F]') }

try {
    # --- 0. הכלים של ה-CI (pwsh ו-python) לפני ה-PATH שנבנה מהפרופיל.
    if ($PathFile -and (Test-Path -LiteralPath $PathFile)) {
        $extra = @(Get-Content -LiteralPath $PathFile -Encoding utf8 | Where-Object { $_ })
        $env:PATH = (($extra + @($env:PATH)) -join ';')
    }

    # --- 1. הסביבה.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $userName = [Environment]::UserName
    $userProfile = $env:USERPROFILE
    $knownLocal = [Environment]::GetFolderPath('LocalApplicationData')
    $temp = [IO.Path]::GetTempPath()
    $programs = [Environment]::GetFolderPath('Programs')
    $fso = New-Object -ComObject Scripting.FileSystemObject
    $profileShort = $fso.GetFolder($userProfile).ShortPath
    $hasShortName = $profileShort -cne $userProfile
    # האסימון: רמת השלמות (Medium באסימון המסונן של UAC, ‏High באסימון מלא) והמאפיינים של
    # Administrators בו. הכותרות של whoami מתורגמות לשפה של Windows, ולכן הן לא נקראות: העמודות
    # נקראות לפי המיקום שלהן (שם, סוג, SID, מאפיינים), והקבוצות לפי ה-SID. כש-whoami לא מחזיר את
    # הקבוצות, השניים נרשמים כלא ידועים, ולא כ"לא חבר".
    $groupLines = @(& whoami /groups /fo csv 2>$null | Where-Object { "$_".Trim() })
    $whoamiExit = $LASTEXITCODE
    $groupRows = @($groupLines | Select-Object -Skip 1 | ConvertFrom-Csv -Header 'name', 'type', 'sid', 'attributes')
    $groupsKnown = $whoamiExit -eq 0 -and $groupRows.Count -gt 0
    $labelRow = $groupRows | Where-Object { "$($_.sid)" -match '^S-1-16-' } | Select-Object -First 1
    $adminRow = $groupRows | Where-Object { "$($_.sid)" -eq 'S-1-5-32-544' } | Select-Object -First 1
    $integrity = if ($groupsKnown) {
        switch ("$($labelRow.sid)") {
            'S-1-16-4096' { 'Low' } 'S-1-16-8192' { 'Medium' } 'S-1-16-8448' { 'Medium Plus' }
            'S-1-16-12288' { 'High' } 'S-1-16-16384' { 'System' }
            '' { 'לא ידועה (אין לה שורה בפלט של whoami)' } default { "לא ידועה ($($labelRow.sid))" }
        }
    } else { $null }
    $environment = [ordered]@{
        user = $userName
        sid = $identity.User.Value
        whoami_groups_exit = $whoamiExit
        administrators_member = if ($groupsKnown) { [bool]$adminRow } else { $null }
        administrators_attributes = if ($groupsKnown -and $adminRow) { "$($adminRow.attributes)" } else { $null }
        integrity_level = $integrity
        user_profile = $userProfile
        user_profile_short = $profileShort
        has_short_name = $hasShortName
        local_app_data_env = $env:LOCALAPPDATA
        local_app_data_known_folder = $knownLocal
        temp = $temp
        start_menu_programs = $programs
        ansi_code_page = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\CodePage').ACP
        os = (Get-CimInstance Win32_OperatingSystem).Caption
        powershell = $PSVersionTable.PSVersion.ToString()
    }
    $script:Report.environment = $environment
    foreach ($key in $environment.Keys) { Write-Session "סביבה: $key = $($environment[$key])" }

    $hebrewUser = Test-NonAscii $userName
    $problems = @()
    foreach ($pair in @(@('הפרופיל', $userProfile), @('LOCALAPPDATA', $env:LOCALAPPDATA),
                        @('LocalAppData של Windows', $knownLocal), @('תפריט התחל', $programs))) {
        if ((Test-NonAscii $pair[1]) -ne $hebrewUser) {
            $problems += "הנתיב של $($pair[0]) ($($pair[1])) לא תואם לשם המשתמש '$userName'"
        }
    }
    if ($env:LOCALAPPDATA -cne $knownLocal) {
        $problems += "LOCALAPPDATA ($env:LOCALAPPDATA) שונה מהתיקייה של Windows ($knownLocal): הסביבה לא נבנתה מהפרופיל"
    }
    # Windows נותן ל-TEMP לפעמים את הצורה הקצרה (8.3) של תיקיית המשתמש. מה שחשוב הוא שהיא
    # התיקייה הזמנית של המשתמש הזה, ולכן משווים את שתיהן בצורה הקצרה.
    $profileTemp = Join-Path $userProfile 'AppData\Local\Temp'
    if (-not (Test-Path -LiteralPath $profileTemp) -or
        $fso.GetFolder($temp).ShortPath -cne $fso.GetFolder($profileTemp).ShortPath) {
        $problems += "TEMP ($temp) היא לא התיקייה הזמנית של המשתמש ($profileTemp)"
    }
    if ($ShortNames -eq 'on' -and (-not $hasShortName -or (Test-NonAscii $profileShort))) {
        $problems += "ביקשנו שם קצר לתיקיית המשתמש, ואין: $profileShort"
    }
    if ($ShortNames -eq 'off' -and $hasShortName) {
        $problems += "ביקשנו תיקיית משתמש בלי שם קצר, ויש: $profileShort"
    }
    $script:Report.environment_problems = $problems
    if ($problems) {
        foreach ($problem in $problems) { Add-Result "FAIL  סביבת הבדיקה: $problem" }
        $script:Report.verdict = 'environment-fail'
        Save-Report
        exit 2
    }
    $shortText = if ($hasShortName) { "יש לה שם קצר ($profileShort)" } else { 'אין לה שם קצר' }
    Add-Result "PASS  סביבת הבדיקה: המשתמש '$userName', תיקיית המשתמש $userProfile ($shortText), דף הקוד של המערכת $($environment.ansi_code_page)"
    $tokenText = if (-not $groupsKnown) {
        "whoami לא החזיר את הקבוצות (קוד $whoamiExit), ולכן רמת השלמות והחברות ב-Administrators לא ידועות"
    } elseif ($adminRow) {
        "רמת שלמות $integrity, ‏חבר ב-Administrators ($($environment.administrators_attributes))"
    } else { "רמת שלמות $integrity, ‏לא חבר ב-Administrators" }
    Add-Result "INFO  האסימון של הסשן: $tokenText"
    Save-Report

    # --- 1א. אבחון: tmpfile() של ה-CRT של Windows (ucrtbase.dll, שגשר בנוי עליו) בתיקייה הזמנית
    # של המשתמש. ‏ashmem של AOSP (libcutils/ashmem-host.cpp) יוצר כל אזור זיכרון משותף דרך tmpfile().
    # זה מידע לאבחון, ולא בדיקה של גשר: התוצאה נרשמת, ולא משנה את קוד היציאה.
    if (-not ('Hameitarim.Crt' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace Hameitarim {
    public static class Crt {
        [DllImport("ucrtbase.dll", CallingConvention = CallingConvention.Cdecl)] public static extern IntPtr tmpfile();
        [DllImport("ucrtbase.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int fclose(IntPtr file);
        [DllImport("ucrtbase.dll", CallingConvention = CallingConvention.Cdecl)] public static extern IntPtr _errno();
        // tmpfile ו-errno באותה קריאה, באותו thread.
        public static int TryTmpfile() {
            IntPtr file = tmpfile();
            if (file != IntPtr.Zero) { fclose(file); return 0; }
            return Marshal.ReadInt32(_errno());
        }
    }
}
'@
    }
    $tmpfileErrno = [Hameitarim.Crt]::TryTmpfile()
    $script:Report.crt_tmpfile_errno = $tmpfileErrno
    if ($tmpfileErrno -eq 0) {
        Add-Result "INFO  אבחון: tmpfile() של ucrtbase.dll יוצר קובץ זמני ב-$temp"
    } else {
        Add-Result "INFO  אבחון: tmpfile() של ucrtbase.dll נכשל ב-$temp (errno $tmpfileErrno). ‏ashmem של AOSP נשען עליו"
    }
    Save-Report

    # --- 2. ההתקנה והאפליקציות, דרך ה-e2e הרגיל של הפרויקט.
    $appList = @($Apps.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $e2eScript = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\e2e\run-e2e.ps1'))
    $e2eOut = Join-Path $OutDir 'e2e'
    $literal = { param([string] $Value) "'" + $Value.Replace("'", "''") + "'" }
    $only = ($appList | ForEach-Object { & $literal $_ }) -join ','
    $command = "& $(& $literal $e2eScript) -Setup $(& $literal $InstallerPath) -OutDir $(& $literal $e2eOut) -Only @($only); exit `$LASTEXITCODE"
    Write-Session "e2e: $command"
    # הפלט של ה-e2e עובר דרך הקונסולה המשותפת. בלי UTF-8, נתיב בעברית מגיע ללוג כסימני שאלה.
    try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { Write-Session "קידוד הקונסולה לא שונה: $($_.Exception.Message)" }
    & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -ExecutionPolicy Bypass -Command $command 2>&1 |
        ForEach-Object { Write-Session "e2e | $_" }
    $e2eExit = $LASTEXITCODE
    $script:Report.e2e_exit = $e2eExit
    $e2eSummary = Join-Path $e2eOut 'summary.txt'
    $e2eLines = if (Test-Path -LiteralPath $e2eSummary) { @(Get-Content -LiteralPath $e2eSummary -Encoding utf8 | Where-Object { $_ -match '^(PASS|FAIL|KNOWN-FAIL) ' }) } else { @() }
    foreach ($line in $e2eLines) { Add-Result "      $line" }

    # --- 2א. הקיצורים בתפריט התחל. ה-e2e קורא קיצור דרך Shell.Application, שקורא את הקובץ כמו
    # סייר הקבצים, וקודם קרא אותו דרך WScript.Shell. כאן כל קיצור נקרא בשתי הדרכים, ושתיהן נרשמות
    # זו לצד זו. כך אפשר להבחין בין קיצור שלא נוצר לבין קיצור שרק אחת הדרכים לא מצליחה לקרוא.
    $appsFolder = Join-Path $programs 'Gesher Apps'
    $shortcuts = @()
    if (Test-Path -LiteralPath $appsFolder) {
        $shellApplication = New-Object -ComObject Shell.Application
        $scriptShell = New-Object -ComObject WScript.Shell
        $namespace = $shellApplication.NameSpace($appsFolder)
        foreach ($file in Get-ChildItem -LiteralPath $appsFolder -Filter *.lnk) {
            $entry = [ordered]@{ name = $file.Name; size = $file.Length }
            try {
                $link = $namespace.ParseName($file.Name).GetLink
                $entry.target = $link.Path
                $entry.arguments = $link.Arguments
            } catch { $entry.shell_application_error = $_.Exception.Message }
            try { $entry.wscript_arguments = $scriptShell.CreateShortcut($file.FullName).Arguments }
            catch { $entry.wscript_error = $_.Exception.Message }
            $shortcuts += $entry
        }
    }
    $script:Report.start_menu_folder = $appsFolder
    $script:Report.start_menu_shortcuts = $shortcuts
    # קריאה שנכשלה נרשמת עם השגיאה, ולא כארגומנטים ריקים.
    $readBy = {
        param($Shortcut, [string] $Way)
        if ($Way -eq 'wscript') {
            if ($Shortcut.wscript_error) { "נכשל ($($Shortcut.wscript_error))" } else { "החזיר '$($Shortcut.wscript_arguments)'" }
        } elseif ($Shortcut.shell_application_error) { "נכשל ($($Shortcut.shell_application_error))" } else { "החזיר '$($Shortcut.target)' '$($Shortcut.arguments)'" }
    }
    foreach ($shortcut in $shortcuts) {
        Write-Session "קיצור: $($shortcut.name) | Shell.Application: $(& $readBy $shortcut 'shell') | WScript.Shell: $(& $readBy $shortcut 'wscript')"
    }
    $unreadable = @($shortcuts | Where-Object { $_.shell_application_error })
    foreach ($package in $appList) {
        $found = @($shortcuts | Where-Object { $_.arguments -match "(^|\s)launch $([regex]::Escape($package))$" })
        if ($found) {
            Add-Result "INFO  קיצור בתפריט התחל ל-$($package): $($found[0].name), נקרא דרך Shell.Application ('$($found[0].target)' '$($found[0].arguments)'). ‏WScript.Shell, שה-e2e קרא בו קודם, $(& $readBy $found[0] 'wscript')"
        } else {
            # קיצור ש-Shell.Application לא הצליח לקרוא יכול להיות הקיצור של האפליקציה הזאת.
            $note = if ($unreadable) {
                $which = if ($unreadable.Count -eq 1) { 'אחד מהם' } else { "$($unreadable.Count) מהם" }
                ". ‏Shell.Application לא הצליח לקרוא $which, ולכן ייתכן שהקיצור ביניהם ($($unreadable[0].name): $($unreadable[0].shell_application_error))"
            } else { '' }
            $inFolder = if ($shortcuts.Count -eq 1) { 'קיצור אחד בתיקייה' } else { "$($shortcuts.Count) קיצורים בתיקייה" }
            Add-Result "INFO  קיצור בתפריט התחל ל-$($package): לא נמצא ב-$appsFolder גם דרך Shell.Application ($inFolder)$note"
        }
    }

    # --- 3. איפה גשר הותקן, ואיזה נתיב הריצה מקבלת.
    $app = Join-Path $env:LOCALAPPDATA 'Programs\Gesher'
    $profileRoot = Join-Path $env:LOCALAPPDATA 'Gesher'
    $installed = Test-Path -LiteralPath (Join-Path $app 'gesher-app.cmd')
    $productFailed = (-not $installed) -or ($e2eExit -ne 0)
    $runtimePaths = [ordered]@{ install = $app; profile = $profileRoot }
    if ($installed) {
        # מה הריצה מקבלת: אותה המרה ש-gesher-app.ps1 עושה ל-ANDROID_DATA ולנתיבי ההתקנה.
        . (Join-Path $app 'gesher-runtime-files.ps1')
        $runtimePaths.android_data = ConvertTo-GesherAndroidPath -Path (Join-Path $profileRoot 'data')
        $runtimePaths.android_install = ConvertTo-GesherAndroidPath -Path $app
    }
    $script:Report.runtime_paths = $runtimePaths
    if ($installed) {
        $route = "נתיב ASCII ($($runtimePaths.android_data))"
        if (Test-NonAscii $runtimePaths.android_data) { $route = "נתיב בעברית ($($runtimePaths.android_data))" }
        Add-Result "PASS  ההתקנה: גשר הותקן ב-$app. הריצה מקבלת את תיקיית הנתונים (ANDROID_DATA) כ$route"
    } else {
        Add-Result "FAIL  ההתקנה: אין $app\gesher-app.cmd אחרי המתקין"
    }

    # --- 4. התקנה מקובץ בשם עברי בתיקיית ההורדות, כמו משתמש שמוריד APK ולוחץ עליו. אפליקציה
    # שה-e2e לא התקין, כדי שזו תהיה התקנה חדשה, עם dex2oat, ולא "כבר מותקן".
    $downloadsPackage = $null
    if ($installed -and $DownloadsApp) {
        . (Join-Path $PSScriptRoot '..\e2e\apks.ps1')
        $manifest = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '..\e2e\apps.json') -Encoding utf8 | ConvertFrom-Json
        $entry = @($manifest.apps | Where-Object { $_.package -ceq $DownloadsApp })
        if ($entry.Count -ne 1) { throw "$DownloadsApp לא מופיע ב-tests/e2e/apps.json" }
        $downloads = Join-Path $userProfile 'Downloads'
        $null = [IO.Directory]::CreateDirectory($downloads)
        $hebrewApk = Join-Path $downloads 'אפליקציה מהאינטרנט.apk'
        Get-PinnedApk $hebrewApk "$($entry[0].package)_$($entry[0].versionCode).apk" $entry[0].sha256 (@(@($manifest.repo) + @($manifest.mirrors)) | Where-Object { $_ })
        $installOut = & (Join-Path $app 'gesher-app.cmd') install $hebrewApk 2>&1 | Out-String
        $installExit = $LASTEXITCODE
        Set-Content -LiteralPath (Join-Path $OutDir 'install-from-downloads.log') -Value $installOut -Encoding utf8
        & (Join-Path $app 'gesher-app.cmd') shutdown 2>&1 | Out-Null
        if ($installExit -eq 0 -and $installOut -match "installed $([regex]::Escape($DownloadsApp))") {
            Add-Result "PASS  התקנה מההורדות: $DownloadsApp הותקן מ-$hebrewApk"
            $downloadsPackage = $DownloadsApp
        } else {
            $productFailed = $true
            $firstLine = (($installOut -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 3) -join ' | '
            Add-Result "FAIL  התקנה מההורדות: $DownloadsApp לא הותקן מ-$hebrewApk (קוד $installExit): $firstLine"
        }
    }

    # --- 5. מה ש-#355 שבר: dex2oat ו-profman תחת פרופיל בנתיב של המשתמש, לכל אפליקציה.
    # המכשיר כותב את system_server.log מההתחלה בכל עלייה, וההתקנה מההורדות (שלב 4) העלתה אותו
    # מחדש. לכן נקראים גם העותקים שה-e2e שמר בסוף שלו, וגם הלוג הנוכחי. כשהמכשיר לא עלה מחדש
    # מאז (בלי שלב 4, או כשהוא נכשל לפני העלייה), הלוג הנוכחי ממשיך את העותק, ולכן נקרא רק הוא,
    # כדי ששום שורה לא תיספר פעמיים. עותק שנלקח באמצע כתיבה של שורה נגמר בשורה חלקית, ואם היא
    # נחתכה באמצע תו בעברית, העותק כבר לא תחילת הלוג הנוכחי. לכן משווים רק את השורות השלמות שבו.
    # מאותה סיבה כל לוג נקרא רק עד השורה השלמה האחרונה שלו: תוצאה שנחתכה לפני קוד היציאה לא
    # נספרת כהצלחה. ה-e2e שומר את העותק לפני שהוא מכבה את המכשיר, ומה שנרשם בין ההעתקה לעלייה
    # הבאה לא נשמר. ‏dexopt.log נשמר בין עליות, ויש בו כל הפעלה של dex2oat ושל profman, עם
    # הארגומנטים שגשר העביר לה. השורה שלה נכתבת לפני שגשר בודק אם לבטל אותה, ולפני שהכלי מתחיל.
    $logs = Join-Path $profileRoot 'logs'
    $readLog = { param([string] $Path) "$(Get-Content -Raw -LiteralPath $Path -Encoding utf8 -ErrorAction SilentlyContinue)" }
    $completeLines = { param([string] $Text) $Text.Substring(0, $Text.LastIndexOf("`n") + 1) }
    $currentLog = Join-Path $logs 'system_server.log'
    $currentText = & $readLog $currentLog
    $serverLogFiles = @(Get-ChildItem -LiteralPath $e2eOut -Filter 'system_server*.log' -File -ErrorAction SilentlyContinue |
        Where-Object {
            $text = & $readLog $_.FullName
            $copy = & $completeLines $text
            -not (($copy -and $currentText.StartsWith($copy, [StringComparison]::Ordinal)) -or
                $currentText.StartsWith($text, [StringComparison]::Ordinal))
        } |
        ForEach-Object { $_.FullName })
    if (Test-Path -LiteralPath $currentLog) { $serverLogFiles += $currentLog }
    $script:Report.server_logs_read = @($serverLogFiles)
    $serverLog = @($serverLogFiles | ForEach-Object {
        $text = & $readLog $_
        $whole = & $completeLines $text
        $tail = $text.Substring($whole.Length)
        if ($tail.Trim()) {
            $label = if ($_ -eq $currentLog) { 'הלוג הנוכחי של שרת המערכת' } else { "העותק $_" }
            Add-Result "INFO  לוגים: $label נגמר בשורה חלקית, והיא לא נבדקה: '$($tail.Substring(0, [Math]::Min(160, $tail.Length)))'"
        }
        $whole
    }) -join "`n"
    $dexoptPath = Join-Path $logs 'dexopt.log'
    $dexoptLog = & $readLog $dexoptPath
    # בלי dexopt.log אין מול מה לספור הפעלות, ולכן ההשוואות למטה לא נעשות.
    $haveDexoptLog = [bool]$dexoptLog.Trim()
    if (-not $haveDexoptLog) { Add-Result "INFO  dexopt.log לא נמצא או ריק ($dexoptPath). לכן הנתיבים שגשר העביר ל-dex2oat ול-profman, ומספר ההפעלות של profman, לא נבדקו" }
    # שורות הפקודה ב-dexopt.log מתחילות ב-"$ ". ארגומנט עם רווח מופיע במירכאות.
    $commands = @($dexoptLog -split "`r?`n" | Where-Object { $_.StartsWith('$ ') })
    $argument = {
        param([string] $Line, [string] $Name)
        $m = [regex]::Match($Line, "`"--$Name=([^`"]+)`"|--$Name=(\S+)")
        if (-not $m.Success) { return $null }
        if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
    }
    $pathKind = { param([string] $Path) if (Test-NonAscii $Path) { 'בעברית' } else { 'ASCII' } }
    # הנתיב הראשון, ואם הוא היה ASCII או בעברית בכל ההפעלות.
    $describe = {
        param([string[]] $Paths)
        $kinds = @($Paths | ForEach-Object { & $pathKind $_ } | Select-Object -Unique)
        $kindText = if ($kinds.Count -gt 1) { 'בחלק מההפעלות ASCII ובחלק בעברית' } else { "נתיב $($kinds[0])" }
        "$($Paths[0]) ($kindText)"
    }
    $appRoot = Join-Path $profileRoot 'data\app'
    $appResults = @()
    foreach ($package in @($appList) + @($downloadsPackage | Where-Object { $_ })) {
        $codeDirs = @(Get-ChildItem -LiteralPath $appRoot -Directory -Filter "$package-*" -ErrorAction SilentlyContinue)
        $vdex = @($codeDirs | ForEach-Object { Join-Path $_.FullName 'oat\x86_64\base.vdex' } |
            Where-Object { (Test-Path -LiteralPath $_) -and (Get-Item -LiteralPath $_).Length -gt 0 })
        $escaped = [regex]::Escape($package)
        # ‏Dexopt.java: קוד -3 הוא ביטול של עבודה ברקע (reason bg-dexopt): כשהמכשיר מפסיק להיות
        # פנוי (למשל אפליקציה בחזית, או התקנה, עדכון או הסרה של אפליקציה), או כשאין מספיק זיכרון
        # פנוי. הכלי עצמו לא נכשל, והקלט נשמר לניסיון נוסף. לכן ביטול נרשם, ולא נחשב כשל. בהתקנה
        # אין ביטול, וקוד -3 שם הוא קוד היציאה של הכלי, כלומר כשל. מיזוג של profman רץ רק ברקע.
        $cancelReason = 'קוד -3: עבודה ברקע בוטלה, כי המכשיר הפסיק להיות פנוי, למשל בגלל אפליקציה בחזית או התקנה, או כי לא היה מספיק זיכרון פנוי'
        $dex2oatLines = @([regex]::Matches($serverLog, "dexopt: $($escaped): dex2oat failed[^\r\n]*") | ForEach-Object { $_.Value })
        $backgroundCancel = 'dex2oat failed \(exit code -3, [^,]+, reason bg-dexopt;'
        $dex2oatCancelled = @($dex2oatLines | Where-Object { $_ -match $backgroundCancel })
        $dex2oatFailed = @($dex2oatLines | Where-Object { $_ -notmatch $backgroundCancel })
        $merged = @([regex]::Matches($serverLog, "dexopt: $($escaped): profman merged[^\r\n]*") | ForEach-Object { $_.Value })
        # ‏Dexopt.java רושם את קוד היציאה של profman כשהוא לא אחד מהקודים הרגילים (1, ‏2, ‏7).
        $profmanCancelled = @($merged | Where-Object { $_ -match ': exit code -3$' })
        $profmanFailed = @($merged | Where-Object { $_ -match ': exit code -?\d+$' -and $_ -notmatch ': exit code -3$' })
        $profmanDone = @($merged | Where-Object { $_ -notmatch ': exit code -?\d+$' })
        $dex2oatCommands = @($commands | Where-Object { $_ -match 'dex2oat(\.exe)?"? ' -and "$(& $argument $_ 'dex-file')" -match "/data/app/$escaped-" })
        $profmanAll = @($commands | Where-Object { $_ -match 'profman(\.exe)?"? ' -and "$(& $argument $_ 'apk')" -match "/data/app/$escaped-" })
        # ל-profman יש שתי פקודות: מיזוג ברקע (--force-merge-and-analyze), שהתוצאה שלו נרשמת כ-"profman
        # merged", וייבוא של פרופיל ענן (base.dm) בהתקנה (--copy-and-update-profile-key), שהתוצאה שלו
        # נרשמת כ-"cloud profile". ב-1.0.0 הייבוא מעביר ל-profman את base.dm ואת ה-APK בנתיב הארוך,
        # ואת פרופיל הייחוס תחת ANDROID_DATA.
        $profmanCommands = @($profmanAll | Where-Object { $_ -match ' --force-merge-and-analyze( |$)' })
        $importCommands = @($profmanAll | Where-Object { $_ -match ' --copy-and-update-profile-key( |$)' })
        $imports = @([regex]::Matches($serverLog, "dexopt: $($escaped): cloud profile [^\r\n]*") | ForEach-Object { $_.Value })
        $importAccepted = @($imports | Where-Object { $_ -match ': cloud profile accepted ' })
        $importRejected = @($imports | Where-Object { $_ -match ': cloud profile rejected \(profman \d+\)' })
        $importBroken = @($imports | Where-Object { $_ -match ': cloud profile (not committed: |rejected \(profman -\d+\))' })
        $importOther = @($imports | Where-Object { $_ -notin $importAccepted -and $_ -notin $importRejected -and $_ -notin $importBroken })
        $importApks = @($importCommands | ForEach-Object { & $argument $_ 'apk' } | Select-Object -Unique)
        $importProfiles = @($importCommands | ForEach-Object { & $argument $_ 'profile-file' } | Where-Object { $_ } | Select-Object -Unique)
        $dexFiles = @($dex2oatCommands | ForEach-Object { & $argument $_ 'dex-file' } | Select-Object -Unique)
        $filters = @($dex2oatCommands | ForEach-Object { & $argument $_ 'compiler-filter' } | Where-Object { $_ } | Select-Object -Unique)
        $profiles = @($profmanCommands | ForEach-Object { & $argument $_ 'profile-file' } | Where-Object { $_ } | Select-Object -Unique)
        $profmanApks = @($profmanCommands | ForEach-Object { & $argument $_ 'apk' } | Select-Object -Unique)
        $entry = [ordered]@{
            package = $package
            code_dirs = @($codeDirs | ForEach-Object { $_.FullName })
            vdex = @($vdex)
            dex2oat_failed = if ($dex2oatFailed) { $dex2oatFailed[0] } else { $null }
            dex2oat_cancelled = @($dex2oatCancelled)
            dex2oat_dex_files = @($dexFiles)
            dex2oat_filters = @($filters)
            profman_invocations = $profmanCommands.Count
            profman = @($merged)
            profman_profile_files = @($profiles)
            profman_apks = @($profmanApks)
            profman_import_invocations = $importCommands.Count
            profman_imports = @($imports)
            profman_import_apks = @($importApks)
            profman_import_profile_files = @($importProfiles)
        }
        $appResults += $entry
        if ($vdex -and -not $dex2oatFailed) {
            $received = if ($dexFiles) { "גשר העביר לו את ה-APK כ-$(& $describe $dexFiles), במסננים $($filters -join ', ')" } else { 'הארגומנטים שלו לא נמצאו ב-dexopt.log' }
            Add-Result "PASS  dex2oat: רץ על $package וכתב base.vdex ($($vdex[0])). $received"
        } else {
            $productFailed = $true
            $why = if ($dex2oatFailed) { $dex2oatFailed[0] } elseif (-not $codeDirs) { "אין תיקיית קוד תחת $appRoot" } else { 'אין base.vdex בתיקיית הקוד' }
            Add-Result "FAIL  dex2oat על $($package): $why"
        }
        if ($dex2oatCancelled) {
            $what = if ($dex2oatCancelled.Count -eq 1) { 'קומפילציה אחת ברקע בוטלה, ולכן היא לא נבדקה' } else { "$($dex2oatCancelled.Count) קומפילציות ברקע בוטלו, ולכן הן לא נבדקו" }
            Add-Result "INFO  dex2oat: על $package $what ($cancelReason)"
        }
        # השם הקצר מחליף רק חלק מהנתיבים, ולכן נרשמים גם הפרופיל וגם ה-APK.
        $profmanText = if ($profmanCommands) {
            $profileDesc = if ($profiles) { & $describe $profiles } else { 'לא נמצא' }
            "גשר העביר לו את הפרופיל כ-$profileDesc, ואת ה-APK כ-$(& $describe $profmanApks)"
        } else { 'הארגומנטים שלו לא נמצאו ב-dexopt.log' }
        if ($profmanFailed) {
            $productFailed = $true
            Add-Result "FAIL  profman: $($profmanFailed[0]). $profmanText"
        } elseif ($profmanDone) {
            $times = if ($profmanDone.Count -eq 1) { 'פעם אחת' } else { "$($profmanDone.Count) פעמים" }
            Add-Result "PASS  profman: מיזג את הפרופילים של $package $times, בלי כשל ($($profmanDone[0])). $profmanText"
        } elseif ($profmanCancelled) {
            # כל התוצאות של מיזוג שנמצאו הן ביטולים. השורה עליהם למטה.
        } elseif ($profmanCommands) {
            Add-Result "INFO  profman: הופעל על $package כדי למזג פרופילים, ואף תוצאה של המיזוג לא נמצאה בלוגים שנשמרו, ולכן הוא לא נבדק. $profmanText"
        } elseif (-not $codeDirs) {
            Add-Result "INFO  profman: לא נבדק על $package, כי האפליקציה לא הותקנה"
        } else {
            Add-Result "INFO  profman: מיזוג של פרופילים לא נמצא ל-$package בלוגים שנשמרו. הוא רץ רק כשהמכשיר פנוי ויש פרופיל חדש, ולכן לא נבדק"
        }
        if ($profmanCancelled) {
            $what = if ($profmanCancelled.Count -eq 1) { 'מיזוג אחד בוטל, ולכן הוא לא נבדק' } else { "$($profmanCancelled.Count) מיזוגים בוטלו, ולכן הם לא נבדקו" }
            Add-Result "INFO  profman: על $package $what ($cancelReason)"
        }
        # כל הפעלה של מיזוג ב-dexopt.log אמורה לרשום שורת "profman merged" ב-system_server.log.
        # תוצאה שלא נשמרה לא נבדקה.
        $unchecked = $profmanCommands.Count - $merged.Count
        if ($haveDexoptLog -and $merged -and $unchecked -gt 0) {
            $what = if ($unchecked -eq 1) { 'ולאחת מהן לא נמצאה תוצאה בלוגים שנשמרו. מה שקרה בה לא נבדק' } else { "ול-$unchecked מהן לא נמצאה תוצאה בלוגים שנשמרו. מה שקרה בהן לא נבדק" }
            Add-Result "INFO  profman: ב-dexopt.log יש $($profmanCommands.Count) הפעלות מיזוג שלו על $package, $what"
        } elseif ($haveDexoptLog -and $unchecked -lt 0) {
            $found = if ($merged.Count -eq 1) { 'נמצאה תוצאה אחת של מיזוג' } else { "נמצאו $($merged.Count) תוצאות של מיזוג" }
            $logged = switch ($profmanCommands.Count) { 0 { 'אין הפעלות מיזוג שלו' } 1 { 'יש רק הפעלת מיזוג אחת שלו' } default { "יש רק $_ הפעלות מיזוג שלו" } }
            Add-Result "INFO  profman: על $package $found, אבל ב-dexopt.log $logged. ייתכן שתוצאות נספרו פעמיים, או ששורה לא נכתבה ל-dexopt.log, ולכן המספר לא אמין"
        }
        # ייבוא של פרופיל ענן רץ רק כשיש ל-APK קובץ base.dm, ולאף אפליקציה ב-apps.json אין כזה.
        # ‏Dexopt.java: כשהפרופיל ב-base.dm חסר, ריק, פגום או לא תואם ל-APK, ‏profman דוחה אותו,
        # וגשר ממשיך בלי הפרופיל. זו התנהגות נכונה, אבל אצל משתמש בשם עברי דחייה יכולה לנבוע גם
        # מהנתיב הארוך שגשר מעביר ל-profman בייבוא. הבדיקה לא מבחינה בין השניים, ולכן דחייה נרשמת
        # כמידע, ומשווים אותה למשתמש הביקורת. ייבוא שלא נשמר (not committed), או ש-profman בו לא
        # רץ עד הסוף (קוד שלילי: התהליך לא נוצר, חרג מהזמן או קרס), הוא כשל.
        $importText = if ($importCommands) {
            $metadataDesc = if ($importProfiles) { & $describe $importProfiles } else { 'לא נמצא' }
            "גשר העביר לו את base.dm כ-$metadataDesc, ואת ה-APK כ-$(& $describe $importApks)"
        } else { 'הארגומנטים שלו לא נמצאו ב-dexopt.log' }
        $importTimes = { param([object[]] $Lines) if ($Lines.Count -gt 1) { " $($Lines.Count) פעמים" } else { '' } }
        if ($importBroken) {
            $productFailed = $true
            Add-Result "FAIL  profman: הייבוא של פרופיל הענן של $package נכשל$(& $importTimes $importBroken) ($($importBroken[0])). $importText"
        } elseif ($importAccepted) {
            Add-Result "PASS  profman: ייבא את פרופיל הענן של $package$(& $importTimes $importAccepted) ($($importAccepted[0])). $importText"
        }
        if ($importRejected) {
            Add-Result "INFO  profman: ייבוא פרופיל הענן של $package נדחה$(& $importTimes $importRejected) ($($importRejected[0])), וגשר המשיך בלי הפרופיל. דחייה יכולה להיות נכונה, כשהפרופיל לא תואם ל-APK, אבל אצל משתמש בשם עברי היא יכולה לנבוע גם מהנתיב הארוך. הבדיקה לא מבחינה בין השניים, ולכן צריך להשוות למשתמש הביקורת. $importText"
        }
        if ($importOther) {
            Add-Result "INFO  profman: תוצאה לא מוכרת של ייבוא פרופיל הענן של $package$(& $importTimes $importOther), ולכן היא לא נבדקה ($($importOther[0]))"
        }
        if (-not $imports -and $importCommands) {
            Add-Result "INFO  profman: ייבוא פרופיל הענן של $package הופעל, והתוצאה שלו לא נמצאה בלוגים שנשמרו, ולכן הוא לא נבדק. $importText"
        }
        $importUnchecked = $importCommands.Count - $imports.Count
        if ($haveDexoptLog -and $imports -and $importUnchecked -gt 0) {
            $what = if ($importUnchecked -eq 1) { 'ולאחת מהן לא נמצאה תוצאה בלוגים שנשמרו. מה שקרה בה לא נבדק' } else { "ול-$importUnchecked מהן לא נמצאה תוצאה בלוגים שנשמרו. מה שקרה בהן לא נבדק" }
            Add-Result "INFO  profman: ב-dexopt.log יש $($importCommands.Count) הפעלות ייבוא של פרופיל ענן על $package, $what"
        } elseif ($haveDexoptLog -and $importUnchecked -lt 0) {
            $logged = switch ($importCommands.Count) { 0 { 'אין הפעלות ייבוא' } 1 { 'יש רק הפעלת ייבוא אחת' } default { "יש רק $_ הפעלות ייבוא" } }
            $found = if ($imports.Count -eq 1) { 'נמצאה תוצאה אחת של ייבוא פרופיל ענן' } else { "נמצאו $($imports.Count) תוצאות של ייבוא פרופיל ענן" }
            Add-Result "INFO  profman: על $package $found, אבל ב-dexopt.log $logged. ייתכן שתוצאות נספרו פעמיים, או ששורה לא נכתבה ל-dexopt.log, ולכן המספר לא אמין"
        }
    }
    $script:Report.apps = $appResults
    # סימן לנתיב שעבר דרך דף קוד שאין בו עברית: רצף של סימני שאלה. סימן בלבד, לא הוכחה.
    $questionRuns = [regex]::Matches($serverLog + "`n" + $dexoptLog, '\?{3,}').Count
    $script:Report.question_mark_runs = $questionRuns
    if ($questionRuns) { Add-Result "INFO  בלוגים של המכשיר יש $questionRuns רצפים של '???'. ייתכן שנתיב עבר דרך דף קוד בלי עברית. כדאי לבדוק ב-gesher-logs" }

    # --- 6. כשהמכשיר לא עלה: אותו משתמש, עם TEMP ו-TMP בנתיב ASCII בלבד. הפרופיל, ההתקנה
    # וה-APK נשארים בנתיבים בעברית. כך נבדק אם הנתיב הזמני הוא מה שעוצר את המכשיר, ואם dex2oat
    # מקבל נתיבים בעברית ב-UTF-8 (#328). התוצאה לא מבטלת את הכשל שלמעלה. השינוי של TEMP ו-TMP
    # חל על התהליכים שהבדיקה מפעילה מכאן והלאה.
    if ($installed -and $productFailed -and $tmpfileErrno -ne 0) {
        $asciiTemp = Join-Path "$env:SystemDrive\" 'GesherTemp'
        $null = [IO.Directory]::CreateDirectory($asciiTemp)
        $savedTemp = $env:TEMP; $savedTmp = $env:TMP
        $env:TEMP = $asciiTemp; $env:TMP = $asciiTemp
        try {
            $retryApk = Get-ChildItem -LiteralPath (Join-Path $savedTemp 'gesher-e2e') -Filter "$($appList[0])_*.apk" -ErrorAction SilentlyContinue | Select-Object -First 1
            # ‏tmpfile() שוב, באותו תהליך. ב-26.11 הוא נכשל שוב עם errno 22 גם אחרי השינוי, והמכשיר,
            # שעולה בתהליכים חדשים, עלה. כנראה ה-CRT שומר את התיקייה הזמנית בקריאה הראשונה שלו
            # בתהליך. זה לא אומת, ולכן התוצאה רק נרשמת.
            $script:Report.ascii_temp_crt_tmpfile_errno = [Hameitarim.Crt]::TryTmpfile()
            if (-not $retryApk) {
                Add-Result "INFO  ניסיון עם TEMP בנתיב ASCII: אין APK של $($appList[0]) מה-e2e, ולכן לא נוסה"
            } else {
                $env:GESHER_APP_WINDOW = 'headless'
                $retryOut = & (Join-Path $app 'gesher-app.cmd') $retryApk.FullName --headless 2>&1 | Out-String
                $retryExit = $LASTEXITCODE
                Remove-Item Env:GESHER_APP_WINDOW -ErrorAction SilentlyContinue
                Set-Content -LiteralPath (Join-Path $OutDir 'ascii-temp-retry.log') -Value $retryOut -Encoding utf8
                & (Join-Path $app 'gesher-app.cmd') shutdown 2>&1 | Out-Null
                $retryVdex = @(Get-ChildItem -LiteralPath $appRoot -Directory -Filter "$($appList[0])-*" -ErrorAction SilentlyContinue |
                    ForEach-Object { Join-Path $_.FullName 'oat\x86_64\base.vdex' } | Where-Object { Test-Path -LiteralPath $_ })
                $script:Report.ascii_temp_retry = [ordered]@{ temp = $asciiTemp; exit = $retryExit; vdex = @($retryVdex) }
                if ($retryExit -eq 0 -and $retryVdex) {
                    Add-Result "INFO  ניסיון עם TEMP ו-TMP ב-$($asciiTemp): המכשיר עלה, $($appList[0]) הותקן, dex2oat רץ עליו וכתב base.vdex תחת הנתיב בעברית ($($retryVdex[0])), והפעלה שלו בלי חלון (‏--headless) הסתיימה בקוד 0. כלומר הנתיב הזמני הוא מה שעצר את המכשיר. שאר הבדיקות לא נוסו כך"
                } else {
                    $tail = (($retryOut -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -Last 3) -join ' | '
                    Add-Result "INFO  ניסיון עם TEMP ו-TMP ב-$($asciiTemp): נכשל גם כך (קוד $retryExit): $tail"
                }
            }
        } finally {
            $env:TEMP = $savedTemp; $env:TMP = $savedTmp
        }
    }

    $script:Report.verdict = if ($productFailed) { 'product-fail' } else { 'pass' }
    Save-Report
    exit $(if ($productFailed) { 1 } else { 0 })
} catch {
    Add-Result "FAIL  הבדיקה עצמה: $($_.Exception.Message) ($($_.InvocationInfo.PositionMessage -replace '\s+', ' '))"
    $script:Report.verdict = 'harness-fail'
    try { Save-Report } catch { }
    exit 2
}
