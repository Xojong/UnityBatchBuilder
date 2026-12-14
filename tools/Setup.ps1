# 빌드 설정: 원본 프로젝트·빌드 대상·빌드 사본(미러)·결과 위치·이름을 물어 settings.json에 저장하고 끝난다.
# 1_setup.bat이 UTF-8로 읽어 실행한다. 다시 실행하면 저장된 값이 기본값으로 나온다 (Enter = 그대로).
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $env:BB_ROOT 'tools\Common.ps1'), [Text.Encoding]::UTF8)))

$Host.UI.RawUI.WindowTitle = '빌드 설정'
Assert-Svn
$old = Read-Settings

function Read-Value([string]$prompt, [string]$default) {
    if ($default) { $answer = Read-Host "$prompt [$default]" }
    else          { $answer = Read-Host $prompt }
    if (-not $answer.Trim()) { return $default }
    return $answer.Trim()
}

function Write-Note([string]$text, [ConsoleColor]$color = [ConsoleColor]::DarkGray) {
    Write-Host "      $text" -ForegroundColor $color
}

Write-Host ''
Write-Host '빌드 설정 ([ ] 안의 값은 Enter로 그대로 씁니다)' -ForegroundColor White
if ($old) { Write-Note "저장된 설정을 고칩니다: $SettingsPath" }
Write-Host ''

# ----- 1. 원본 프로젝트 -----
# 기본값: 저장된 값, 없으면 이 도구 폴더 옆(위 폴더와 그 바로 아래)에서 찾은 Unity 프로젝트
$default = ''
if ($old -and $old.Original) { $default = $old.Original }
else {
    $found = @(Find-UnityProjects (Split-Path $ToolRoot))
    if ($found.Count -eq 1) { $default = $found[0] }
}
while ($true) {
    $path = Resolve-InputPath (Read-Value '1. 원본 Unity 프로젝트 위치' $default)
    $found = @(Find-UnityProjects $path)
    if ($found.Count -eq 0) { Write-Note 'Unity 프로젝트가 아닙니다 (Assets, ProjectSettings 폴더가 있는 곳).' Yellow; continue }
    if ($found.Count -gt 1) {
        Write-Note '이 안에 Unity 프로젝트가 여러 개입니다. 하나를 골라 그 경로를 넣으세요:' Yellow
        $found | ForEach-Object { Write-Note "  $_" Yellow }
        continue
    }
    $original = $found[0]
    $svnUrl = Get-SvnInfo $original 'url'
    if (-not $svnUrl) { Write-Note 'SVN 작업 사본이 아닙니다. 빌드 사본은 SVN에서 받아 만듭니다.' Yellow; continue }
    break
}
$wcRoot = (Get-SvnInfo $original 'wc-root') -replace '/', '\'
$version = Get-UnityVersion $original
Write-Note "SVN: $svnUrl"

$unityPath = ''
$unity = Find-UnityEditor $version ''
if ($unity) { Write-Note "Unity $version : $unity" }
else {
    Write-Note "이 PC에서 Unity $version 을 찾지 못했습니다 (Unity Hub 설치 폴더 기준)." Yellow
    while ($true) {
        $default = ''
        if ($old -and $old.UnityPath) { $default = $old.UnityPath }
        $path = Resolve-InputPath (Read-Value "   Unity $version 의 Unity.exe 경로 (비우면 나중에 설치)" $default)
        if (-not $path) { break }
        if ((Test-Path -LiteralPath $path) -and (Get-EditorVersion $path) -eq $version) { $unity = $path; $unityPath = $path; break }
        Write-Note "Unity $version 의 Unity.exe가 아닙니다 ($(Get-EditorVersion $path))." Yellow
    }
}
Write-Host ''

# ----- 2. 빌드 대상 -----
$keys = @($Targets.Keys)
for ($i = 0; $i -lt $keys.Count; $i++) {
    $mark = ''
    if ($unity -and -not (Test-UnityModule $unity $keys[$i])) { $mark = '  (이 Unity에 모듈 없음)' }
    Write-Host ('   {0}) {1}{2}' -f ($i + 1), $Targets[$keys[$i]].Label, $mark)
}
$default = '1'
if ($old -and $old.Target -and $keys -contains $old.Target) { $default = [string]([array]::IndexOf($keys, $old.Target) + 1) }
while ($true) {
    $answer = Read-Value '2. 빌드 대상 번호' $default
    $index = 0
    if ([int]::TryParse($answer, [ref]$index) -and $index -ge 1 -and $index -le $keys.Count) { $target = $keys[$index - 1]; break }
    Write-Note "1~$($keys.Count) 중에서 고르세요." Yellow
}
$suffix = $Targets[$target].Suffix
if ($unity -and -not (Test-UnityModule $unity $target)) {
    Write-Note "이 Unity에 $($Targets[$target].Label) 빌드 모듈이 없습니다. 빌드 전에 Unity Hub > 설치 > 모듈 추가에서 넣으세요." Yellow
}
Write-Host ''

# ----- 3. 빌드 사본 (미러) -----
# 대상마다 사본이 하나 (Library가 플랫폼마다 따로 쌓인다). 기본값: 원본 SVN 폴더 옆에 <프로젝트 폴더 이름>_<대상>
$default = ''
if ($old -and $old.Mirror -and $old.Target -eq $target -and $old.SvnUrl -eq $svnUrl) { $default = $old.Mirror }
else {
    $base = $wcRoot
    if (-not $base) { $base = $original }
    $default = Join-Path (Split-Path $base) ('{0}_{1}' -f (Split-Path $original -Leaf), $suffix)
}
Write-Note '빌드 전용 SVN 사본입니다. 커밋된 상태만 빌드하며, 빌드 때마다 사본의 수정 사항은 버립니다.'
while ($true) {
    $mirror = Resolve-InputPath (Read-Value '3. 빌드 사본(미러) 위치' $default)
    if (-not $mirror) { continue }
    if ((Test-PathInside $mirror $original) -or (Test-PathInside $original $mirror) -or ($wcRoot -and (Test-PathInside $mirror $wcRoot))) {
        Write-Note '원본 SVN 작업 사본 밖의 다른 폴더여야 합니다.' Yellow; continue
    }
    $mirrorUrl = Get-SvnInfo $mirror 'url'
    if ($mirrorUrl) {
        if ($mirrorUrl -ne $svnUrl) { Write-Note "다른 SVN 경로의 사본입니다 ($mirrorUrl)." Yellow; continue }
        $mirrorRev = Get-SvnInfo $mirror 'revision'
        if (Test-Path (Join-Path $mirror 'Library')) { Write-Note "이미 있는 사본을 씁니다 (r$mirrorRev)." }
        else { Write-Note "이미 있는 사본을 씁니다 (r$mirrorRev). 아직 Unity로 연 적이 없어 첫 빌드 때 에셋 임포트부터 합니다." }
        break
    }
    if ((Test-Path -LiteralPath $mirror) -and @(Get-ChildItem -LiteralPath $mirror -Force).Count -gt 0) {
        Write-Note 'SVN 사본이 아닌 폴더에 파일이 있습니다. 비어 있거나 없는 폴더를 넣으세요.' Yellow; continue
    }
    if (-not (Test-Path -LiteralPath ([IO.Path]::GetPathRoot($mirror)))) { Write-Note '없는 드라이브입니다.' Yellow; continue }
    Write-Note '첫 빌드 때 SVN에서 받고(체크아웃) 에셋 임포트까지 합니다. 오래 걸리니 퇴근 전에 돌려 두세요.'
    break
}
Write-Host ''

# ----- 4. 결과 위치 -----
$default = ''
if ($old -and $old.OutRoot) { $default = $old.OutRoot }
else { $default = Join-Path ([IO.Path]::GetPathRoot($original)) 'Build' }
while ($true) {
    $outRoot = Resolve-InputPath (Read-Value '4. 빌드 결과 위치' $default)
    if (-not $outRoot) { continue }
    if (Test-PathInside $outRoot $mirror) { Write-Note '빌드 사본 밖이어야 합니다.' Yellow; continue }
    if (-not (Test-Path -LiteralPath ([IO.Path]::GetPathRoot($outRoot)))) { Write-Note '없는 드라이브입니다.' Yellow; continue }
    break
}

# ----- 5. 결과 이름 -----
$default = ''
if ($old -and $old.Name -and $old.Target -eq $target) { $default = $old.Name }
else {
    $product = (Get-ProjectSetting $original 'productName') -replace '[\\/:*?"<>|\s]+', '-'
    if (-not $product) { $product = Split-Path $original -Leaf }
    $default = "$product-$suffix"
}
while ($true) {
    $name = (Read-Value '5. 결과 폴더 이름 앞부분' $default) -replace '[\\/:*?"<>|]+', '-'
    if ($name) { break }
}
$bundle = Get-ProjectSetting $original 'bundleVersion'
Write-Note ('예: {0}\{1}-v{2}-{3}-r리비전' -f $outRoot, $name, $bundle, (Get-Date -Format 'yyMMdd'))

# ----- 저장 -----
$settings = [ordered]@{
    Original  = $original
    SvnUrl    = $svnUrl
    Target    = $target
    Mirror    = $mirror
    OutRoot   = $outRoot
    Name      = $name
    UnityPath = $unityPath   # 비어 있으면 빌드 때마다 사본의 Unity 버전으로 찾는다
    WebGLCodeOptimization = 'BuildTimes'   # WebGL Code Optimization (BuildTimes·RuntimeSpeed·RuntimeSpeedLTO·DiskSize·DiskSizeLTO)
}
if ($old -and $old.WebGLCodeOptimization) { $settings.WebGLCodeOptimization = $old.WebGLCodeOptimization }
Save-Settings $settings

Write-Host ''
Write-Host "저장했습니다: $SettingsPath" -ForegroundColor Green
Write-Host '이제 2_build.bat을 실행하면 이 설정대로 빌드합니다.'
if (-not $unity) { Write-Host "빌드 전에 Unity $version 을 설치하세요." -ForegroundColor Yellow }
