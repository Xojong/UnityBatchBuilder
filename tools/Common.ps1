# 배치 빌드 도구 공통 함수. Setup.ps1·Build.ps1이 읽어 들인다 (Windows PowerShell 5.1 기준).
# 도구 폴더 위치는 bat이 $env:BB_ROOT로 넘긴다.

$ToolRoot = $env:BB_ROOT.TrimEnd('\')
$SettingsPath = Join-Path $ToolRoot 'settings.json'

# 빌드 대상: -buildTarget 인자, Unity 모듈 폴더(Editor\Data\PlaybackEngines), 사본 폴더 꼬리, Unity BuildTarget 이름
$Targets = [ordered]@{
    'WebGL'   = @{ Arg = 'WebGL';   Module = 'WebGLSupport';             Suffix = 'Web';     Unity = 'WebGL';               Label = 'WebGL (웹)' }
    'Windows' = @{ Arg = 'Win64';   Module = 'windowsstandalonesupport'; Suffix = 'Win';     Unity = 'StandaloneWindows64'; Label = 'Windows 64비트' }
    'Android' = @{ Arg = 'Android'; Module = 'AndroidPlayer';            Suffix = 'Android'; Unity = 'Android';             Label = 'Android (APK)' }
    'iOS'     = @{ Arg = 'iOS';     Module = 'iOSSupport';               Suffix = 'iOS';     Unity = 'iOS';                 Label = 'iOS (Xcode 프로젝트까지)' }
}

# 끝 알림에 쓰는 빌드 이름. Build.ps1이 맨 앞에서 채운다. 비어 있으면(1_setup) 알리지 않는다
$NoticeName = ''

function Stop-WithError([string]$message) {
    Write-Host ''
    Write-Host "실패: $message" -ForegroundColor Red
    if ($NoticeName) { Show-Notice "빌드 실패 - $NoticeName" $message }
    exit 1
}

# Ctrl+C로 취소했을 때
function Stop-Cancelled([string]$message) {
    Write-Host $message -ForegroundColor Yellow
    if ($NoticeName) { Show-Notice "빌드 취소 - $NoticeName" $message }
    exit 1
}

# 빌드가 끝났음을 Windows 알림(토스트)으로 알린다. 콘솔이 가려 있어도 화면 구석에 뜬다.
# 저절로 사라지지 않고 "닫기"를 누를 때까지 화면에 남는다 (scenario="reminder". 버튼이 하나는 있어야 적용된다).
# 포커스를 가져가지 않고 기다리지도 않는다. 알림의 앱 이름은 "Windows PowerShell"이다 (시작 메뉴에 등록된 앱 ID를 빌려 쓴다)
function Show-Notice([string]$title, [string]$message) {
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        # 제목 + 본문 두 줄까지. 콘솔용 들여쓰기는 뺀다
        $lines = @($title) + @($message -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -First 2)
        $texts = ($lines | ForEach-Object { '<text>' + [Security.SecurityElement]::Escape($_) + '</text>' }) -join ''
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast scenario=`"reminder`"><visual><binding template=`"ToastGeneric`">$texts</binding></visual>" +
            '<actions><action content="닫기" arguments="dismiss" activationType="system"/></actions></toast>')
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show([Windows.UI.Notifications.ToastNotification]::new($xml))
    }
    catch { Write-Host "알림을 띄우지 못했습니다: $($_.Exception.Message)" -ForegroundColor DarkGray }
}

function Format-Time([TimeSpan]$time) {
    '{0:00}:{1:00}' -f [int][Math]::Floor($time.TotalMinutes), $time.Seconds
}

# 붙여 넣은 따옴표·끝 역슬래시를 떼고 전체 경로로
function Resolve-InputPath([string]$text) {
    $text = $text.Trim().Trim('"').Trim()
    if (-not $text) { return '' }
    try { return [IO.Path]::GetFullPath($text).TrimEnd('\') } catch { return '' }
}

function Test-SamePath([string]$a, [string]$b) {
    $a.TrimEnd('\') -ieq $b.TrimEnd('\')
}

# $child가 $parent와 같거나 그 안에 있다
function Test-PathInside([string]$child, [string]$parent) {
    $c = $child.TrimEnd('\') + '\'
    $p = $parent.TrimEnd('\') + '\'
    $c.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)
}

function Read-Settings {
    if (-not (Test-Path $SettingsPath)) { return $null }
    try { return [IO.File]::ReadAllText($SettingsPath, [Text.Encoding]::UTF8) | ConvertFrom-Json }
    catch { return $null }
}

function Save-Settings($settings) {
    $json = $settings | ConvertTo-Json
    [IO.File]::WriteAllText($SettingsPath, $json, (New-Object Text.UTF8Encoding $false))
}

# ----- Unity 프로젝트·에디터 -----
function Test-UnityProject([string]$path) {
    $path -and (Test-Path (Join-Path $path 'ProjectSettings\ProjectVersion.txt')) -and (Test-Path (Join-Path $path 'Assets'))
}

# 입력한 곳이 Unity 프로젝트면 그대로, 아니면 바로 아래 폴더에서 찾는다 (SVN 루트를 넣어도 되게)
function Find-UnityProjects([string]$path) {
    if (Test-UnityProject $path) { return @($path) }
    if (-not (Test-Path $path -PathType Container)) { return @() }
    @(Get-ChildItem -LiteralPath $path -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-UnityProject $_.FullName } | ForEach-Object { $_.FullName })
}

function Get-ProjectSetting([string]$project, [string]$key) {
    $file = Join-Path $project 'ProjectSettings\ProjectSettings.asset'
    if (-not (Test-Path $file)) { return '' }
    $match = Select-String -LiteralPath $file -Pattern "^\s*$key\s*:\s*(.*)$" | Select-Object -First 1
    if ($match) { return $match.Matches[0].Groups[1].Value.Trim() }
    return ''
}

function Get-UnityVersion([string]$project) {
    $file = Join-Path $project 'ProjectSettings\ProjectVersion.txt'
    if (-not (Test-Path $file)) { return '' }
    $match = Select-String -LiteralPath $file -Pattern '^m_EditorVersion:\s*(\S+)' | Select-Object -First 1
    if ($match) { return $match.Matches[0].Groups[1].Value }
    return ''
}

# Unity.exe의 제품 버전 "6000.3.10f1_e35f0c77bd8e"에서 앞부분
function Get-EditorVersion([string]$exe) {
    try { return ((Get-Item -LiteralPath $exe).VersionInfo.ProductVersion -split '[_ ]')[0] } catch { return '' }
}

# 프로젝트 버전과 같은 Unity.exe를 찾는다: Hub 기본 설치 폴더, Hub 보조 설치 폴더, Hub가 기억하는 에디터 목록, 직접 지정한 경로
function Find-UnityEditor([string]$version, [string]$manualPath) {
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    if ($manualPath) { $candidates.Add($manualPath) }
    $roots = @(Join-Path $env:ProgramFiles 'Unity\Hub\Editor')
    $hub = Join-Path $env:APPDATA 'UnityHub'
    try {
        $secondary = [IO.File]::ReadAllText((Join-Path $hub 'secondaryInstallPath.json')) | ConvertFrom-Json
        if ($secondary) { $roots += $secondary }
    } catch {}
    foreach ($root in $roots) { $candidates.Add((Join-Path $root "$version\Editor\Unity.exe")) }
    foreach ($file in 'installedEditorBinaryMetadata.json', 'editors-v2.json') {
        $path = Join-Path $hub $file
        if (-not (Test-Path $path)) { continue }
        foreach ($m in [regex]::Matches([IO.File]::ReadAllText($path), '"([^"]+?\\\\Unity\.exe)"')) {
            $candidates.Add(($m.Groups[1].Value -replace '\\\\', '\'))
        }
    }
    foreach ($exe in $candidates) {
        if ((Test-Path -LiteralPath $exe) -and (Get-EditorVersion $exe) -eq $version) { return $exe }
    }
    return ''
}

function Test-UnityModule([string]$exe, [string]$target) {
    Test-Path (Join-Path (Split-Path $exe) ('Data\PlaybackEngines\' + $Targets[$target].Module))
}

# 사본이 Unity에서 열려 있으면 Temp\UnityLockfile을 독점으로 열 수 없다
function Test-ProjectOpen([string]$project) {
    $lock = Join-Path $project 'Temp\UnityLockfile'
    if (-not (Test-Path $lock)) { return $false }
    try { [IO.File]::Open($lock, 'Open', 'Read', 'None').Close(); return $false }
    catch { return $true }
}

# ----- SVN -----
# svn 명령줄 도구가 없으면 svn info가 조용히 실패해 "SVN 작업 사본이 아닙니다"로 잘못 보이므로 먼저 막는다
function Assert-Svn {
    if (Get-Command svn.exe -ErrorAction SilentlyContinue) { return }
    Stop-WithError ('svn 명령줄 도구를 찾지 못했습니다. TortoiseSVN 설치 프로그램을 다시 실행해 "command line client tools"를 켜고 설치한 뒤 ' +
        '이 창을 닫고 다시 실행하세요.')
}

function Get-SvnInfo([string]$path, [string]$item) {
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    $value = & svn info --show-item $item $path 2>$null
    if ($LASTEXITCODE) { return '' }
    return "$value".Trim()
}
