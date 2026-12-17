# 빌드: settings.json(1_setup.bat에서 만든 것)대로 빌드 사본을 커밋된 최신(또는 지정 리비전)으로 맞추고, Unity를 화면 없이 띄워 빌드한다.
# 2_build.bat이 UTF-8로 읽어 실행한다.
# - 사본이 없으면 SVN에서 받는다(체크아웃). 처음 여는 사본은 Unity가 -buildTarget 대상으로 바로 임포트하므로 플랫폼 전환이 따로 없다.
# - 빌드 함수(tools\Unity\K3iBatchBuild.cs)는 사본의 Assets\K3iBatchBuild에만 넣는다. 원본 프로젝트에는 아무것도 넣지 않는다.
# - 진행 상황(단계·셰이더 variant 수·경과 시간·게이지)은 로그를 따라 읽어 창 아래쪽에 고쳐 쓴다.
# - Ctrl+C = 취소 (SVN·Unity와 하위 프로세스를 끝낸다). 창을 그냥 닫으면 Unity는 뒤에서 계속 빌드한다.
# - 끝나면(성공·실패·취소) 콘솔이 가려 있어도 알 수 있게 닫을 때까지 남는 Windows 알림을 띄운다 (Common.ps1의 Show-Notice).
param([string]$Revision)
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $env:BB_ROOT 'tools\Common.ps1'), [Text.Encoding]::UTF8)))

$NoticeName = Split-Path $ToolRoot -Leaf   # 설정을 읽기 전의 실패도 도구 폴더 이름으로 알린다. 설정을 읽으면 결과 이름으로 바꾼다
Assert-Svn
$settings = Read-Settings
if (-not $settings -or -not $settings.Mirror -or -not $settings.SvnUrl -or -not $Targets.Contains([string]$settings.Target)) {
    Stop-WithError "설정이 없거나 깨졌습니다. 먼저 1_setup.bat을 실행하세요. ($SettingsPath)"
}
$Mirror = $settings.Mirror
$Target = $Targets[[string]$settings.Target]
$Host.UI.RawUI.WindowTitle = "빌드: $($settings.Name)"
if ($settings.Name) { $NoticeName = $settings.Name }
$started = Get-Date

# ----- 진행 상황 표시: 창 아래쪽 몇 줄을 제자리에서 고쳐 쓴다 -----
$state = @{
    Stage = ''; Detail = ''; Shader = ''; Extra = ''
    Imports = 0; Shaders = 0; Passes = 0; Variants = 0; CacheHits = 0; Files = 0
    Done = 0; Total = 0; Approx = $false
    Errors = New-Object 'System.Collections.Generic.List[string]'
    Result = ''; Cancelled = $false
    BlockTop = -1   # 고쳐 쓰는 칸의 첫 줄 (아직 안 그렸으면 -1)
}
$BlockLines = 5
$BarWidth = 40

# 콘솔에서 한글 등은 두 칸을 차지한다. 줄이 넘쳐 다음 줄로 밀리면 고쳐 쓰는 칸이 어긋나므로 칸 수로 자르고 채운다
function Get-CharWidth([char]$c) {
    $n = [int]$c
    if (($n -ge 0x1100 -and $n -le 0x115F) -or ($n -ge 0x2E80 -and $n -le 0xA4CF) -or ($n -ge 0xAC00 -and $n -le 0xD7A3) -or
        ($n -ge 0xF900 -and $n -le 0xFAFF) -or ($n -ge 0xFE30 -and $n -le 0xFE4F) -or ($n -ge 0xFF00 -and $n -le 0xFF60) -or
        ($n -ge 0xFFE0 -and $n -le 0xFFE6)) { return 2 }
    return 1
}

function Format-Cell([string]$text, [int]$width) {
    $builder = New-Object Text.StringBuilder
    $used = 0
    foreach ($c in $text.ToCharArray()) {
        $w = Get-CharWidth $c
        if ($used + $w -gt $width) { break }
        [void]$builder.Append($c)
        $used += $w
    }
    [void]$builder.Append(' ', [Math]::Max(0, $width - $used))
    $builder.ToString()
}

function Get-LineWidth { [Math]::Max(40, [Console]::WindowWidth - 1) }

# 진행 칸 위에 기록 한 줄을 남긴다 (진행 칸은 한 줄 아래로 다시 그린다)
function Write-Above([string]$text, [ConsoleColor]$color = [ConsoleColor]::Gray) {
    if ($state.BlockTop -ge 0) { [Console]::SetCursorPosition(0, $state.BlockTop) }
    Write-Host (Format-Cell $text (Get-LineWidth)) -ForegroundColor $color
    if ($state.BlockTop -ge 0) {
        $state.BlockTop = [Console]::CursorTop
        Show-Status
    }
}

function Set-Stage([string]$stage) {
    if ($state.Stage -eq $stage) { return }
    $state.Stage = $stage
    $state.Done = 0
    $state.Total = 0
    $state.Approx = $false
    $state.Extra = ''
    Write-Above ('      {0}  {1}' -f (Format-Time ((Get-Date) - $started)), $stage)
}

function Show-Status {
    $width = Get-LineWidth
    if ($state.BlockTop -lt 0) { $state.BlockTop = [Console]::CursorTop }
    [Console]::SetCursorPosition(0, $state.BlockTop)

    $title = '  경과 {0}  |  {1}' -f (Format-Time ((Get-Date) - $started)), $state.Stage
    if ($state.Extra) { $title += "  |  $($state.Extra)" }
    Write-Host (Format-Cell $title $width) -ForegroundColor White

    $stats = ''
    if ($state.Shaders) {
        $stats = '  셰이더 {0:N0}개  |  패스 {1:N0}  |  variant 컴파일 {2:N0}  |  캐시에서 {3:N0}' -f $state.Shaders, $state.Passes, $state.Variants, $state.CacheHits
    }
    Write-Host (Format-Cell $stats $width) -ForegroundColor Gray

    # 게이지: 막대만 배경색을 쓴다
    Write-Host '  ' -NoNewline
    if ($state.Total -gt 0) {
        $bar = [Math]::Max(10, [Math]::Min($BarWidth, $width - 24))   # 창이 좁으면 막대를 줄여 줄이 넘치지 않게
        $ratio = [Math]::Min(1.0, $state.Done / $state.Total)
        $filled = [int][Math]::Round($bar * $ratio)
        if ($filled -gt 0) { Write-Host (' ' * $filled) -NoNewline -BackgroundColor DarkGreen }
        if ($filled -lt $bar) { Write-Host (' ' * ($bar - $filled)) -NoNewline -BackgroundColor DarkGray }
        $approx = ''
        if ($state.Approx) { $approx = '약 ' }
        $label = ' {0,3}%  {1}/{2}{3}' -f [int]($ratio * 100), $state.Done, $approx, $state.Total
        Write-Host (Format-Cell $label ($width - 2 - $bar)) -ForegroundColor Gray
    }
    else { Write-Host (Format-Cell '' ($width - 2)) }

    Write-Host (Format-Cell ('  ' + $state.Detail) $width) -ForegroundColor DarkGray
    Write-Host (Format-Cell '  Ctrl+C: 취소' $width) -NoNewline -ForegroundColor DarkGray
    # 마지막 줄은 줄바꿈 없이 끝내 화면 맨 아래에서 다시 그려도 밀려 올라가지 않게 한다
    $state.BlockTop = [Console]::CursorTop - ($BlockLines - 1)
}

function Clear-Status {
    if ($state.BlockTop -lt 0) { return }
    $width = Get-LineWidth
    [Console]::SetCursorPosition(0, $state.BlockTop)
    for ($i = 0; $i -lt $BlockLines - 1; $i++) { Write-Host (' ' * $width) }
    Write-Host (' ' * $width) -NoNewline
    [Console]::SetCursorPosition(0, $state.BlockTop)
    $state.BlockTop = -1
}

# 프로세스가 끝날 때까지 로그 파일을 따라 읽으며($lineHandler 함수에 한 줄씩) 진행 칸을 고쳐 그린다.
# Ctrl+C면 프로세스 트리를 끝내고 $state.Cancelled = $true
function Watch-Process($process, [string]$logPath, [string]$lineHandler, [Text.Encoding]$encoding, [switch]$Bee) {
    $reader = $null
    $pending = ''
    [Console]::TreatControlCAsInput = $true   # Ctrl+C를 키로 받아 직접 취소한다 (그냥 두면 이 창만 끝나고 Unity는 계속 돈다)
    try {
        Show-Status
        while ($true) {
            $exited = $process.HasExited   # 먼저 보고 나서 로그를 마저 읽어야 마지막 줄을 놓치지 않는다
            if (-not $reader -and (Test-Path $logPath)) {
                $stream = New-Object IO.FileStream($logPath, 'Open', 'Read', 'ReadWrite, Delete')
                $reader = New-Object IO.StreamReader($stream, $encoding)
            }
            if ($reader) {
                $chunk = $reader.ReadToEnd()
                if ($chunk) {
                    $lines = ($pending + $chunk) -split "`r?`n"
                    $pending = $lines[-1]   # 아직 줄바꿈이 안 온 마지막 조각은 다음에 이어 붙인다
                    for ($i = 0; $i -lt $lines.Length - 1; $i++) { & $lineHandler $lines[$i] }
                }
            }
            if ($Bee) { Read-BeeLog }
            if ($exited) { break }

            while ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                if ($key.Key -eq 'C' -and ($key.Modifiers -band [ConsoleModifiers]::Control)) { $state.Cancelled = $true }
            }
            if ($state.Cancelled) {
                Write-Above '      취소합니다 (하위 프로세스까지 종료)...' Yellow
                & taskkill.exe /PID $process.Id /T /F 2>&1 | Out-Null
                $process.WaitForExit()
                break
            }

            Show-Status
            Start-Sleep -Milliseconds 500
        }
        if ($pending -and -not $state.Cancelled) { & $lineHandler $pending }
    }
    finally {
        if ($reader) { $reader.Close() }
        Clear-Status
        [Console]::TreatControlCAsInput = $false
    }
}

# ----- SVN: 출력을 임시 파일로 받아 따라 읽는다 -----
$SvnEncoding = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)

function Read-SvnLine([string]$line) {
    # "A    E:\...\Assets\a.png", " U   ...", "Updated to revision 100." 같은 줄 중 파일 줄만 센다
    if ($line -match '^[ADUCGERB ]{1,4}\s+(\S.*)$') {
        $state.Files++
        $state.Done = $state.Files
        $state.Extra = '파일 {0:N0}개' -f $state.Files
        $path = $Matches[1]
        if (Test-PathInside $path $Mirror) { $path = $path.Substring($Mirror.Length).TrimStart('\') }
        $state.Detail = $path
    }
    elseif ($line -match '^svn: E\d+') {
        if ($state.Errors.Count -lt 10) { $state.Errors.Add($line.Trim()) }
    }
}

function Invoke-Svn([string]$stage, [string]$arguments, [int]$approxTotal) {
    Set-Stage $stage
    $state.Files = 0
    $state.Errors.Clear()
    if ($approxTotal -gt 0) { $state.Total = $approxTotal; $state.Approx = $true }
    $svnLog = Join-Path $env:TEMP ('K3iBatchBuild-svn-{0}.log' -f (Get-Date -Format 'yyMMdd-HHmmss'))
    $info = New-Object Diagnostics.ProcessStartInfo 'cmd.exe', ('/c svn {0} --non-interactive > "{1}" 2>&1' -f $arguments, $svnLog)
    $info.UseShellExecute = $false
    $process = [Diagnostics.Process]::Start($info)
    Watch-Process $process $svnLog 'Read-SvnLine' $SvnEncoding
    $code = $process.ExitCode
    if ($state.Cancelled) {
        Stop-Cancelled ('취소했습니다 ({0}). 받던 사본은 그대로 두고 다음 실행 때 이어서 받습니다.' -f (Format-Time ((Get-Date) - $started)))
    }
    if ($code) {
        $state.Errors | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkYellow }
        Stop-WithError "svn $($arguments.Split(' ')[0]) (네트워크·로그인을 확인하세요)"
    }
    Remove-Item $svnLog -ErrorAction SilentlyContinue
    if ($state.Files) { Write-Host ('      파일 {0:N0}개' -f $state.Files) }
}

# 원본에서 버전 관리되는 폴더의 항목 수 (체크아웃 게이지의 어림값. 원본이 없으면 0)
function Get-ApproxItemCount([string]$project) {
    if (-not (Test-UnityProject $project)) { return 0 }
    $count = 0
    foreach ($folder in 'Assets', 'Packages', 'ProjectSettings') {
        $path = Join-Path $project $folder
        if (-not (Test-Path $path)) { continue }
        try { $count += [IO.Directory]::GetFileSystemEntries($path, '*', 'AllDirectories').Length + 1 }
        catch {}
    }
    return $count
}

# ----- 1. 사본 준비: 없으면 체크아웃, 있으면 업데이트 -----
$revArg = ''
if ($Revision) { $revArg = "-r $Revision" }
$mirrorUrl = Get-SvnInfo $Mirror 'url'
if (-not $mirrorUrl) {
    if ((Test-Path -LiteralPath $Mirror) -and @(Get-ChildItem -LiteralPath $Mirror -Force).Count -gt 0) {
        Stop-WithError "빌드 사본 위치에 SVN 사본이 아닌 파일이 있습니다. 비우거나 1_setup.bat에서 다른 위치를 고르세요. ($Mirror)"
    }
    Write-Host "[1/3] 빌드 사본 받기 (처음 한 번): $($settings.SvnUrl)"
    Write-Host "      -> $Mirror"
    Invoke-Svn 'SVN 체크아웃' ('checkout {0} "{1}" "{2}"' -f $revArg, $settings.SvnUrl, $Mirror) (Get-ApproxItemCount $settings.Original)
}
else {
    if ($mirrorUrl -ne $settings.SvnUrl) { Stop-WithError "빌드 사본이 다른 SVN 경로를 가리킵니다 ($mirrorUrl). 1_setup.bat을 다시 실행하세요." }
    if (Test-ProjectOpen $Mirror) { Stop-WithError "빌드 사본이 Unity에서 열려 있습니다. 닫고 다시 실행하세요. ($Mirror)" }
    Write-Host "[1/3] 빌드 사본 SVN 업데이트: $Mirror"
    # 지난번에 중간에 끊긴 SVN 작업을 정리하고, 빌드 전용 사본이라 바뀐 파일은 버린다.
    # 업데이트 뒤에 한 번 더 되돌린다: 사본 Unity가 만든 파일이 커밋된 파일과 겹친 경우 서버 내용으로 맞춘다.
    & svn cleanup -q $Mirror 2>&1 | Out-Null
    & svn revert -R -q $Mirror
    if ($LASTEXITCODE) { Stop-WithError 'svn revert' }
    Invoke-Svn 'SVN 업데이트' ('update --force {0} "{1}"' -f $revArg, $Mirror) 0
    & svn revert -R -q $Mirror
}
$rev = Get-SvnInfo $Mirror 'revision'
if (-not (Test-UnityProject $Mirror)) { Stop-WithError "빌드 사본이 Unity 프로젝트가 아닙니다 ($($settings.SvnUrl)). 1_setup.bat에서 원본을 다시 고르세요." }
$ver = Get-ProjectSetting $Mirror 'bundleVersion'
Write-Host "      r$rev, 버전 $ver"

# ----- 2. Unity 찾기, 빌드 함수 넣기 -----
$version = Get-UnityVersion $Mirror
$unity = Find-UnityEditor $version $settings.UnityPath
if (-not $unity) { Stop-WithError "이 PC에서 Unity $version 을 찾지 못했습니다. Unity Hub로 설치하거나 1_setup.bat에서 Unity.exe 경로를 넣으세요." }
if (-not (Test-UnityModule $unity $settings.Target)) {
    Stop-WithError "Unity $version 에 $($Target.Label) 빌드 모듈이 없습니다. Unity Hub > 설치 > 모듈 추가에서 넣으세요."
}

# 빌드 함수: 내용이 다를 때만 복사한다 (같은 파일을 다시 쓰면 Unity가 매번 다시 컴파일한다)
$helperDir = Join-Path $Mirror 'Assets\K3iBatchBuild'
if (-not (Test-Path $helperDir)) { New-Item -ItemType Directory $helperDir | Out-Null }
foreach ($file in Get-ChildItem (Join-Path $ToolRoot 'tools\Unity') -File) {
    $dest = Join-Path $helperDir $file.Name
    if (-not (Test-Path $dest) -or (Get-FileHash $dest).Hash -ne (Get-FileHash $file.FullName).Hash) {
        Copy-Item $file.FullName $dest -Force
    }
}

$firstOpen = -not (Test-Path (Join-Path $Mirror 'Library'))
$out = Join-Path $settings.OutRoot ('{0}-v{1}-{2}-r{3}' -f $settings.Name, $ver, (Get-Date -Format 'yyMMdd'), $rev)
if (-not (Test-Path (Join-Path $Mirror 'Logs'))) { New-Item -ItemType Directory (Join-Path $Mirror 'Logs') | Out-Null }
$log = Join-Path $Mirror ('Logs\BatchBuild-r{0}-{1}.log' -f $rev, (Get-Date -Format 'yyMMdd-HHmm'))
Write-Host "[2/3] Unity $version ($unity)"
if ($firstOpen) { Write-Host '      처음 여는 사본이라 에셋 임포트부터 합니다 (오래 걸림). 플랫폼 전환은 따로 하지 않습니다.' -ForegroundColor DarkGray }

# ----- 3. Unity 빌드 -----
# Unity 6.3 배치 빌드 로그 형식 (12-14 실제 로그로 확인):
#   Compiling shader "Universal Render Pipeline/Lit"
#     Pass Copy (vp, gles3) finished in 0.08 seconds. Local cache hits 0 (...), remote cache hits 0 (...), compiled 2 variants (...), skipped 0 variants.
#     [514s] 812 / 1344 variants ready          <- 큰 패스는 1분쯤마다
#   [857/803    0s] BuildPlayerDataGenerator ...  <- Bee 빌드 단계 (전체 수가 도중에 늘어 넘기도 한다)
$CodeStage = '코드 빌드'
function Read-LogLine([string]$line) {
    if ($line -match '^Compiling shader "(.+?)"') {
        Set-Stage '셰이더 컴파일'
        $state.Shaders++
        $state.Shader = $Matches[1]
        $state.Done = 0
        $state.Total = 0
        $state.Detail = $state.Shader
    }
    elseif ($line -match '^\s*Pass (.+?) \(.*\) finished in .*Local cache hits (\d+).*compiled (\d+) variants') {
        $state.Passes++
        $state.CacheHits += [int]$Matches[2]
        $state.Variants += [int]$Matches[3]
        $state.Done = 0
        $state.Total = 0
        $state.Detail = "$($state.Shader) / $($Matches[1])"
    }
    elseif ($line -match '^\s*\[\d+s\] (\d+) / (\d+) variants ready') {
        $state.Done = [int]$Matches[1]
        $state.Total = [int]$Matches[2]
        $state.Detail = "$($state.Shader): variant $($Matches[1]) / $($Matches[2])"
    }
    elseif ($line -match '^\[\s*(\d+)/\s*(\d+)\s+\d+s\] (.+)') {
        if ($state.Stage -eq '셰이더 컴파일') { Set-Stage $CodeStage }
        $state.Done = [int]$Matches[1]
        $state.Total = [int]$Matches[2]
        $state.Detail = $Matches[3]
    }
    elseif ($line -match '^DisplayProgressbar: (.+)') { Set-Stage $Matches[1].Trim() }
    elseif ($line -match 'Initial Refresh Start') { Set-Stage '프로젝트 열기 (에셋 확인)' }
    elseif ($line -match 'Start importing (.+?) using') {
        Set-Stage '에셋 임포트'
        $state.Imports++
        $state.Extra = '임포트 {0:N0}개' -f $state.Imports
        $state.Detail = $Matches[1]
    }
    elseif ($line -match 'error CS\d+') {
        $text = $line.Trim()
        if ($state.Errors.Count -lt 15 -and -not $state.Errors.Contains($text)) { $state.Errors.Add($text) }
    }
    elseif ($line -match "executeMethod class '.+' could not be found") {
        $state.Result = '빌드 함수를 찾지 못했습니다 (컴파일 오류 확인)'
    }
    elseif ($line -match '\[K3iBatchBuild\] (Succeeded|Failed): (.+)') { $state.Result = "$($Matches[1]): $($Matches[2].Trim())" }
}

# 코드 빌드(IL2CPP 등) 단계는 Unity 로그에 거의 안 남고, Bee가 사본의 Library\Bee\tundra.log.json에 작업 하나 끝날 때마다 한 줄씩 쓴다:
#   {"msg":"init","dagFile":"Library/Bee/Player794475b7.dag",...}   <- Bee 실행마다 파일을 새로 쓴다 (스크립트 컴파일 때도)
#   {"msg":"noderesult","processed_node_count":700,"number_of_nodes_ever_queued":731,"annotation":"C_WebGL_wasm .../vesoy1c14p4e.o",...}
# Bee가 쓰는 파일이라 열어 둔 채로 두지 않고, 읽을 때마다 열고 바로 닫는다
$beeLog = Join-Path $Mirror 'Library\Bee\tundra.log.json'
$state.BeePos = 0
$state.BeePending = ''
$state.BeePlayer = $false

function Read-BeeLine([string]$line) {
    if ($line -match '^\{"msg":"init","dagFile":"([^"]*)"') {
        $state.BeePlayer = $Matches[1] -like '*Player*'
        if ($state.BeePlayer) { Set-Stage $CodeStage }
    }
    elseif ($state.BeePlayer -and $line -match '"processed_node_count":(\d+),"number_of_nodes_ever_queued":(\d+),"annotation":"((?:[^"\\]|\\.)*)"') {
        $state.Done = [int]$Matches[1]
        $state.Total = [int]$Matches[2]
        $state.Detail = $Matches[3] -replace '\\\\', '\'
    }
}

function Read-BeeLog {
    if (-not (Test-Path $beeLog)) { return }
    $chunk = ''
    try {
        $beeStream = New-Object IO.FileStream($beeLog, 'Open', 'Read', 'ReadWrite, Delete')
        try {
            if ($beeStream.Length -lt $state.BeePos) {   # 새 Bee 실행이 파일을 새로 썼다
                $state.BeePos = 0
                $state.BeePending = ''
                $state.BeePlayer = $false
            }
            if ($beeStream.Length -eq $state.BeePos) { return }
            [void]$beeStream.Seek($state.BeePos, 'Begin')
            $beeReader = New-Object IO.StreamReader($beeStream, [Text.Encoding]::UTF8)
            $chunk = $beeReader.ReadToEnd()
            $state.BeePos = $beeStream.Position
        }
        finally { $beeStream.Dispose() }
    }
    catch { return }   # Bee가 쓰는 중이라 못 열면 다음에 읽는다
    $lines = ($state.BeePending + $chunk) -split "`r?`n"
    $state.BeePending = $lines[-1]
    for ($i = 0; $i -lt $lines.Length - 1; $i++) { Read-BeeLine $lines[$i] }
}

if (Test-Path $beeLog) { $state.BeePos = (Get-Item $beeLog).Length }   # 지난 빌드의 내용은 건너뛴다
Write-Host "[3/3] Unity $($Target.Label) 빌드 (화면 없음, Ctrl+C로 취소)"
Write-Host "      결과: $out"
Write-Host "      로그: $log"

$outExisted = Test-Path $out
$arguments = '-batchmode -quit -projectPath "{0}" -buildTarget {1} -executeMethod K3i.BatchBuild.BatchBuild.Build -k3iTarget {2} -k3iOut "{3}" -logFile "{4}"' -f `
    $Mirror, $Target.Arg, $Target.Unity, $out, $log
if ($settings.Target -eq 'WebGL' -and $settings.WebGLCodeOptimization) { $arguments += " -k3iWebGLCodeOptimization $($settings.WebGLCodeOptimization)" }
$info = New-Object Diagnostics.ProcessStartInfo $unity, $arguments
$info.UseShellExecute = $false
$process = [Diagnostics.Process]::Start($info)
Set-Stage 'Unity 시작'
$state.Errors.Clear()
Watch-Process $process $log 'Read-LogLine' ([Text.Encoding]::UTF8) -Bee
$elapsed = (Get-Date) - $started

# ----- 결과 -----
if ($state.Cancelled) {
    # 끝나지 않은 결과 폴더는 지운다 (이번에 새로 생긴 것만)
    if (-not $outExisted -and (Test-Path $out)) { Remove-Item -Recurse -Force $out -ErrorAction SilentlyContinue }
    Stop-Cancelled ('취소했습니다 ({0}). 사본은 그대로 두고 다음 실행 때 이어서 씁니다.' -f (Format-Time $elapsed))
}

if ($process.ExitCode -ne 0 -or $state.Result -notlike 'Succeeded*') {
    if ($state.Errors.Count) {
        Write-Host '  컴파일 오류:' -ForegroundColor DarkYellow
        $state.Errors | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkYellow }
    }
    elseif (-not $state.Result) {
        Write-Host '  로그 끝부분:' -ForegroundColor DarkYellow
        Get-Content $log -Tail 40 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() } |
            Select-Object -Last 12 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkYellow }
    }
    $reason = if ($state.Result) { $state.Result } else { "Unity 종료 코드 $($process.ExitCode)" }
    Stop-WithError "$reason`n      로그: $log"
}

if ($state.Shaders) {
    Write-Host ('      셰이더 {0:N0}개  |  패스 {1:N0}  |  variant 컴파일 {2:N0}  |  캐시에서 {3:N0}' -f $state.Shaders, $state.Passes, $state.Variants, $state.CacheHits)
}
Write-Host ('완료: r{0} -> {1} (총 {2})' -f $rev, $out, (Format-Time $elapsed)) -ForegroundColor Green
Show-Notice "빌드 완료 - $NoticeName" ("r{0} -> {1}`n총 {2}" -f $rev, $out, (Format-Time $elapsed))
