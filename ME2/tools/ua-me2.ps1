# Українізатор Mass Effect 2 (Legendary Edition): встановлення й видалення.
# Запускати через install.bat або uninstall.bat поруч із цією папкою.
# Розрахований на Windows PowerShell 5.1 (є в кожній Windows 10 і 11).
# Коди виходу: 0 — готово; 2 — зупинено з поясненням; 3 — видалено не все (немає резервних копій).
param(
    [ValidateSet('install', 'uninstall')][string]$Action = 'install',
    [string]$GamePath = '',
    [switch]$Yes
)
$ErrorActionPreference = 'Stop'
$OnWindows = ($env:OS -eq 'Windows_NT')
$Root = Split-Path -Parent $PSScriptRoot
$Title = 'Українізатор Mass Effect 2'
$Latin1 = [System.Text.Encoding]::GetEncoding(28591)

function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color }

# Join-Path у PowerShell 5.1 падає на шляхах із неіснуючим диском, тому шляхи складаємо засобами .NET
function P([string]$a, [string]$b) { return [System.IO.Path]::Combine($a, $b) }

function Finish([int]$code) {
    if (-not $Yes) { Write-Host ''; [void](Read-Host 'Натисніть Enter, щоб закрити вікно') }
    exit $code
}

function Fail([string]$text) {
    Write-Host ''
    Say $text 'Red'
    Finish 2
}

function Ask([string]$question) {
    if ($Yes) { return $true }
    if ($OnWindows) {
        Add-Type -AssemblyName System.Windows.Forms
        $owner = New-Object System.Windows.Forms.Form
        $owner.TopMost = $true
        $r = [System.Windows.Forms.MessageBox]::Show($owner, $question, $Title, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        $owner.Dispose()
        return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
    }
    $a = Read-Host ($question + ' (так / ні)')
    return ($a -match '^\s*(т|так|y|yes)\s*$')
}

function Get-Sha256([string]$path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
}

# ---------- пошук гри

function Test-BioGame([string]$path) {
    if (-not $path) { return $false }
    return ((Test-Path -LiteralPath (P $path 'PCConsoleTOC.bin')) -and (Test-Path -LiteralPath (P $path 'CookedPCConsole\BIOGame_INT.tlk')))
}

function Resolve-BioGame([string]$path) {
    if (-not $path) { return $null }
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    foreach ($sub in @('', 'BioGame', 'ME2\BioGame', 'Game\ME2\BioGame')) {
        if ($sub) { $c = P $path $sub } else { $c = $path }
        if (Test-BioGame $c) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

function Find-Game {
    $roots = New-Object System.Collections.Generic.List[string]
    $steam = $null
    foreach ($key in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam')) {
        try {
            $v = Get-ItemProperty -LiteralPath $key -ErrorAction Stop
            if ($v.SteamPath) { $steam = [string]$v.SteamPath } elseif ($v.InstallPath) { $steam = [string]$v.InstallPath }
        } catch { }
        if ($steam) { break }
    }
    if ($steam) {
        $steam = $steam -replace '/', '\'
        $roots.Add($steam)
        $vdf = P $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            $text = [System.IO.File]::ReadAllText($vdf)
            foreach ($m in [regex]::Matches($text, '"path"\s+"([^"]+)"')) { $roots.Add(($m.Groups[1].Value -replace '\\\\', '\')) }
        }
    }
    $roots.Add('C:\Program Files (x86)\Steam')
    foreach ($r in $roots) {
        $found = Resolve-BioGame (P $r 'steamapps\common\Mass Effect Legendary Edition')
        if ($found) { return $found }
    }
    $other = @()
    if ($env:ProgramFiles) { $other += (P $env:ProgramFiles 'EA Games\Mass Effect Legendary Edition') }
    if (${env:ProgramFiles(x86)}) { $other += (P ${env:ProgramFiles(x86)} 'Origin Games\Mass Effect Legendary Edition') }
    foreach ($p in $other) {
        $found = Resolve-BioGame $p
        if ($found) { return $found }
    }
    return $null
}

function Pick-Folder {
    if (-not $OnWindows -or $Yes) { return $null }
    Add-Type -AssemblyName System.Windows.Forms
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Виберіть папку гри «Mass Effect Legendary Edition»'
    $d.ShowNewFolderButton = $false
    if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $d.SelectedPath }
    return $null
}

# ---------- PCConsoleTOC.bin: запис = ushort довжина, ushort прапорці, uint розмір, 20 байтів SHA1, шлях із нулем у кінці

function Get-TocTarget([string]$bio, [string]$rel) {
    $parts = $rel -split '/'
    if ($parts[0] -eq 'DLC') {
        return @{ Toc = (P $bio ('DLC\' + $parts[1] + '\PCConsoleTOC.bin')); Entry = (($parts[2..($parts.Length - 1)]) -join '\') }
    }
    return @{ Toc = (P $bio 'PCConsoleTOC.bin'); Entry = ('BioGame\' + ($parts -join '\')) }
}

function Find-TocEntry([byte[]]$bytes, [string]$entry, [string]$tocPath) {
    $text = $Latin1.GetString($bytes)
    $needle = $entry + [char]0
    $i = $text.IndexOf($needle, [System.StringComparison]::OrdinalIgnoreCase)
    if ($i -lt 0) { throw "У файлі $tocPath немає запису $entry." }
    if ($text.IndexOf($needle, $i + 1, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { throw "У файлі $tocPath запис $entry трапляється більше одного разу." }
    $start = $i - 28
    if ($start -lt 0) { throw "Невідомий формат файлу $tocPath." }
    $len = [BitConverter]::ToUInt16($bytes, $start)
    if ($len -lt (28 + $needle.Length) -or $len -gt (28 + $needle.Length + 3)) { throw "Невідомий формат запису $entry у файлі $tocPath." }
    return ($start + 4)
}

function Set-TocSize([string]$tocPath, [string]$entry, [long]$size) {
    $bytes = [System.IO.File]::ReadAllBytes($tocPath)
    $at = Find-TocEntry $bytes $entry $tocPath
    $old = [BitConverter]::ToUInt32($bytes, $at)
    if ($old -ne $size) {
        $nb = [BitConverter]::GetBytes([uint32]$size)
        [Array]::Copy($nb, 0, $bytes, $at, 4)
        [System.IO.File]::WriteAllBytes($tocPath, $bytes)
    }
}

# ---------- підготовка

# будь-яка непередбачена помилка: показати її й не закривати вікно
trap { Fail ('Помилка: ' + $_.Exception.Message) }

function Test-Writable([string]$dir) {
    $t = P $dir ('ua_write_test_' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($t, 'x')
        Remove-Item -LiteralPath $t -Force
        return $true
    } catch { return $false }
}

function Test-Admin {
    if (-not $OnWindows) { return $true }
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$manifestPath = P $PSScriptRoot 'manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath)) { Fail 'Не знайдено файл tools\manifest.json. Розпакуйте архів повністю й запустіть install.bat із розпакованої папки.' }
$manifest = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$files = @($manifest.files)

Say ''
Say ("{0} — {1}" -f $Title, $manifest.version) 'Cyan'
Say 'Переклад зроблено штучним інтелектом і не вичитано людиною. Це тестова збірка.' 'Yellow'
Say ''

# гра
$bio = $null
if ($GamePath) {
    $bio = Resolve-BioGame $GamePath
    if (-not $bio) { Fail "У папці «$GamePath» немає Mass Effect 2 Legendary Edition." }
} else {
    $bio = Find-Game
    if (-not $bio) {
        Say 'Гру не знайдено автоматично. Виберіть папку «Mass Effect Legendary Edition» у вікні, що відкриється.' 'Yellow'
        $picked = Pick-Folder
        if ($picked) { $bio = Resolve-BioGame $picked }
        if (-not $bio) { Fail 'Папку Mass Effect 2 Legendary Edition не знайдено. Перевірте, що гру встановлено, і спробуйте ще раз.' }
    }
}
Say "Гра: $bio"

# гра не має бути запущена
while ($OnWindows -and (Get-Process -Name 'MassEffect2' -ErrorAction SilentlyContinue)) {
    if (-not (Ask 'Mass Effect 2 зараз запущено. Закрийте гру й натисніть «Так», щоб продовжити.')) { Fail 'Скасовано: гру не закрито.' }
}

# права на запис
if (-not (Test-Writable (P $bio 'CookedPCConsole'))) {
    if (Test-Admin) { Fail 'Немає дозволу на запис у папку гри навіть із правами адміністратора.' }
    Say 'Для запису в папку гри потрібні права адміністратора. Windows зараз попросить дозвіл; роботу буде продовжено в новому вікні.' 'Yellow'
    $argList = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Action {1} -GamePath "{2}"' -f $PSCommandPath, $Action, $bio
    try { Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList } catch { Fail 'Дозволу не надано. Нічого не змінено.' }
    exit 0
}

$backupDir = P (Split-Path -Parent $bio) 'UA_backup'

# ---------- встановлення

if ($Action -eq 'install') {
    $plan = @()
    foreach ($f in $files) {
        $src = P $Root ('files\' + ($f.path -replace '/', '\'))
        $dst = P $bio ($f.path -replace '/', '\')
        $bak = P $backupDir ($f.path -replace '/', '\')
        if (-not (Test-Path -LiteralPath $src)) { Fail "В архіві бракує файлу files\$($f.path). Розпакуйте архів повністю." }
        if ((Get-Sha256 $src) -ne $f.sha256) { Fail "Файл files\$($f.path) пошкоджено. Завантажте архів ще раз." }
        if (-not (Test-Path -LiteralPath $dst)) { Fail "У грі немає файлу $($f.path). Можливо, це не Mass Effect 2 Legendary Edition або гру встановлено не повністю." }
        $t = Get-TocTarget $bio $f.path
        if (-not (Test-Path -LiteralPath $t.Toc)) { Fail "У грі немає файлу $($t.Toc)." }
        try { [void](Find-TocEntry ([System.IO.File]::ReadAllBytes($t.Toc)) $t.Entry $t.Toc) } catch { Fail $_.Exception.Message }
        $cur = Get-Sha256 $dst
        if ($cur -eq $f.sha256) { $state = 'ours' } elseif ($cur -eq $f.original_sha256) { $state = 'original' } else { $state = 'other' }
        $plan += [pscustomobject]@{ Path = $f.path; Src = $src; Dst = $dst; Bak = $bak; State = $state; Toc = $t.Toc; Entry = $t.Entry; HasBackup = (Test-Path -LiteralPath $bak) }
    }

    $unknown = @($plan | Where-Object { $_.State -eq 'other' -and -not $_.HasBackup })
    if ($unknown.Count -gt 0) {
        $list = ($unknown | ForEach-Object { $_.Path }) -join "`n"
        $q = "Ці файли гри відрізняються і від оригіналу, і від українізатора (інша версія гри або інший мод):`n`n$list`n`nЇх буде збережено в резервну копію й замінено. Продовжити?"
        if (-not (Ask $q)) { Fail 'Скасовано. Нічого не змінено.' }
    }

    foreach ($p in $plan) {
        if ($p.State -ne 'ours') {
            if (-not $p.HasBackup) {
                [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $p.Bak))
                [System.IO.File]::Copy($p.Dst, $p.Bak, $false)
            }
            [System.IO.File]::Copy($p.Src, $p.Dst, $true)
        }
        Set-TocSize $p.Toc $p.Entry ((Get-Item -LiteralPath $p.Dst).Length)
        if ((Get-Sha256 $p.Dst) -ne (Get-Sha256 $p.Src)) { Fail "Не вдалося записати $($p.Path)." }
        if ($p.State -eq 'ours') { Say ("  {0}: уже встановлено" -f $p.Path) } else { Say ("  {0}: встановлено" -f $p.Path) 'Green' }
    }
    if (Test-Path -LiteralPath $backupDir) {
        [System.IO.File]::WriteAllText((P $backupDir 'README.txt'), "Резервні копії оригінальних файлів Mass Effect 2, які замінив українізатор.`r`nПовернути їх: uninstall.bat з архіву українізатора. Встановлено: $($manifest.version).`r`n", [System.Text.Encoding]::UTF8)
    }
    Say ''
    Say 'Готово. Українізатор встановлено.' 'Green'
    Say 'У налаштуваннях гри мова тексту має бути англійська (English): український текст стоїть на її місці.'
    Finish 0
}

# ---------- видалення

$missing = @()
foreach ($f in $files) {
    $dst = P $bio ($f.path -replace '/', '\')
    $bak = P $backupDir ($f.path -replace '/', '\')
    $t = Get-TocTarget $bio $f.path
    if (Test-Path -LiteralPath $bak) {
        [System.IO.File]::Copy($bak, $dst, $true)
        Set-TocSize $t.Toc $t.Entry ((Get-Item -LiteralPath $dst).Length)
        Say ("  {0}: оригінал повернуто" -f $f.path) 'Green'
    } elseif ((Test-Path -LiteralPath $dst) -and ((Get-Sha256 $dst) -eq $f.original_sha256)) {
        Set-TocSize $t.Toc $t.Entry ((Get-Item -LiteralPath $dst).Length)
        Say ("  {0}: уже оригінальний" -f $f.path)
    } else {
        $missing += $f.path
        Say ("  {0}: резервної копії немає" -f $f.path) 'Yellow'
    }
}
Say ''
if ($missing.Count -gt 0) {
    Say 'Для частини файлів резервної копії немає. Щоб повернути оригінал повністю, у Steam:' 'Yellow'
    Say '  правою кнопкою на грі → Властивості → Встановлені файли → Перевірити цілісність файлів гри.' 'Yellow'
    Say '  (В EA app: Бібліотека → три крапки біля гри → Відновити.)' 'Yellow'
    Finish 3
}
if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
Say 'Готово. Оригінальну англійську версію повернуто.' 'Green'
Finish 0
