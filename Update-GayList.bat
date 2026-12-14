<# :
@echo off
rem Gay List updater. Double click: the newest release from GitHub goes into Interface\AddOns.
rem "Update-GayList.bat check" only looks which version is installed and which is out.
setlocal
set "GL_SELF=%~f0"
set "GL_ARG=%~1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([ScriptBlock]::Create([IO.File]::ReadAllText($env:GL_SELF, [Text.Encoding]::UTF8)))"
set "GL_CODE=%ERRORLEVEL%"
if not defined GL_NOPAUSE pause
exit /b %GL_CODE%
#>

# From here on PowerShell. The addon is taken from one fixed address, the newest release of
# its own repository, and only a folder named GayList inside Interface\AddOns is ever written.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Address = 'https://github.com/mycopok/GayList/releases/latest/download/GayList.zip'
$LookOnly = $env:GL_ARG -eq 'check'
# Russian words for a Russian Windows; GL_LANG=ru or en forces one
$Russian = if ($env:GL_LANG) { $env:GL_LANG -eq 'ru' } else { (Get-UICulture).Name -like 'ru*' -or (Get-Culture).Name -like 'ru*' }

function Say([string]$inRussian, [string]$inEnglish) {
    if ($Russian) { Write-Host $inRussian } else { Write-Host $inEnglish }
}

function Get-AddonVersion([string]$folder) {
    $toc = Join-Path $folder 'GayList.toc'
    if (-not (Test-Path -LiteralPath $toc)) { return $null }
    foreach ($line in [IO.File]::ReadAllLines($toc)) {
        if ($line -match '^## Version:\s*(\S+)') { return $Matches[1] }
    }
    return $null
}

function Compare-Version([string]$one, [string]$other) {
    try { return ([version]$one).CompareTo([version]$other) } catch { return [string]::CompareOrdinal($one, $other) }
}

Say 'Gay List: обновление' 'Gay List updater'
Write-Host ''

# Where the addon lives. This file inside Interface\AddOns (or inside the GayList folder): that
# place. Anywhere else: every game folder of this computer that has Gay List installed.
$here = Split-Path -Parent $env:GL_SELF
$places = @()
if ((Split-Path -Leaf $here) -ieq 'AddOns') {
    $places += $here
} elseif ((Split-Path -Leaf $here) -ieq 'GayList' -and (Split-Path -Leaf (Split-Path -Parent $here)) -ieq 'AddOns') {
    $places += (Split-Path -Parent $here)
} else {
    $roots = @()
    foreach ($key in 'HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft', 'HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft') {
        try {
            $path = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).InstallPath
            if ($path) {
                $path = $path.TrimEnd('\')
                $roots += $path
                $roots += (Split-Path -Parent $path)
            }
        } catch { }
    }
    if (${env:ProgramFiles(x86)}) { $roots += (Join-Path ${env:ProgramFiles(x86)} 'World of Warcraft') }
    if ($env:ProgramFiles) { $roots += (Join-Path $env:ProgramFiles 'World of Warcraft') }
    foreach ($root in ($roots | Select-Object -Unique)) {
        if ($root -and (Test-Path -LiteralPath $root)) {
            foreach ($flavor in @(Get-ChildItem -LiteralPath $root -Directory -Filter '_*_' -ErrorAction SilentlyContinue)) {
                $addons = Join-Path $flavor.FullName 'Interface\AddOns'
                if (Test-Path -LiteralPath (Join-Path $addons 'GayList\GayList.toc')) { $places += $addons }
            }
        }
    }
    $places = @($places | Select-Object -Unique)
}
if ($places.Count -eq 0) {
    Say 'Не нашёл, где стоит Gay List.' 'Could not find where Gay List is installed.'
    Say 'Положи этот файл в папку игры World of Warcraft\_forever_\Interface\AddOns и запусти ещё раз.' 'Put this file into the game folder World of Warcraft\_forever_\Interface\AddOns and run it again.'
    exit 2
}

$code = 0
$work = Join-Path ([IO.Path]::GetTempPath()) ('GayListUpdate_' + [Guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $archive = Join-Path $work 'GayList.zip'
        Invoke-WebRequest -Uri $Address -OutFile $archive -UseBasicParsing
        Expand-Archive -LiteralPath $archive -DestinationPath (Join-Path $work 'new')
    } catch {
        Say ('Не получилось скачать новую версию: ' + $_.Exception.Message) ('Could not download the new version: ' + $_.Exception.Message)
        Say 'Проверь интернет и запусти ещё раз.' 'Check the connection and run it again.'
        exit 1
    }
    $fresh = Join-Path $work 'new\GayList'
    $new = Get-AddonVersion $fresh
    if (-not $new) { throw 'the archive holds no GayList\GayList.toc with a version' }

    foreach ($addons in $places) {
        $folder = Join-Path $addons 'GayList'
        $old = Get-AddonVersion $folder
        if ((Test-Path -LiteralPath $folder) -and -not $old) {
            # a folder with this name that is not the addon: never touched
            Say "Папка $folder есть, но это не Gay List: не трогаю." "The folder $folder is there but it is not Gay List: left alone."
            $code = 1
        } elseif ($old -and (Compare-Version $old $new) -eq 0) {
            Say "Уже стоит последняя версия $new." "The newest version $new is installed already."
            Say "Папка: $folder" "Folder: $folder"
        } elseif ($old -and (Compare-Version $old $new) -gt 0) {
            Say "У тебя версия $old, она новее выложенной ${new}: ничего не меняю." "Your version $old is newer than the released ${new}: nothing changed."
        } elseif ($LookOnly) {
            if ($old) {
                Say "Есть обновление: $old -> $new." "An update is out: $old -> $new."
            } else {
                Say "Gay List здесь ещё не стоит, последняя версия $new." "Gay List is not installed here yet, the newest version is $new."
            }
            Say "Папка: $folder" "Folder: $folder"
        } else {
            & robocopy $fresh $folder /MIR /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
            if ($LASTEXITCODE -ge 8 -or (Get-AddonVersion $folder) -ne $new) {
                throw "copying into $folder failed (robocopy $LASTEXITCODE)"
            }
            if ($old) {
                Say "Готово: $old -> $new." "Done: $old -> $new."
            } else {
                Say "Готово: поставил Gay List $new." "Done: Gay List $new is installed."
            }
            Say "Папка: $folder" "Folder: $folder"
            Say 'Если игра открыта, набери в чате /reload. Список и настройки на месте.' 'If the game is open, type /reload in the chat. Your list and settings are kept.'
        }
        Write-Host ''
    }
} catch {
    Say ('Не получилось: ' + $_.Exception.Message) ('It did not work: ' + $_.Exception.Message)
    $code = 1
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
exit $code
