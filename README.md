# UnityBatchBuilder

Unity 배치 빌드 도구의 설계와 동작을 적은 문서다. 사용법은 `사용법.txt`를 본다.

## 1. 목적

- **WebGL 빌드 시간 단축**
  - 에디터에서 플랫폼을 바꾸지 않는다.
  - 빌드 전용 SVN 사본(미러)이 대상 플랫폼의 Library와 셰이더 캐시를 계속 갖고 있어서, 두 번째 빌드부터는 바뀐 것만 다시 처리한다.
- **자동화**
  - 커밋한 뒤 `2_build.bat`을 한 번 실행하면 사본 업데이트부터 빌드까지 끝난다.
  - 사본이 없으면 체크아웃과 첫 임포트까지 한다.
  - Unity를 화면 없이 실행하므로 빌드를 걸어 두고 자리를 떠도 된다.
- 커밋된 상태만 빌드한다.
- 폴더째 복사해 프로젝트마다 하나씩 쓴다. 대상은 WebGL·Windows·Android·iOS 중에서 고른다.

## 2. 파일 구성

| 파일 | 역할 |
|---|---|
| `1_setup.bat` | 대화형 설정. `tools\Setup.ps1`을 실행한다 |
| `2_build.bat [리비전]` | 빌드. `tools\Build.ps1`을 실행한다. 인자가 없으면 최신(HEAD) |
| `tools\Common.ps1` | 공통: 설정 읽기·쓰기, 빌드 대상 표, Unity 프로젝트·에디터·모듈 찾기, 잠김 검사, svn info, 끝 알림 |
| `tools\Setup.ps1` | 원본·대상·사본·결과 위치·이름 다섯 가지를 묻고 `settings.json`에 저장한다 |
| `tools\Build.ps1` | 사본 준비 → 빌드 함수 넣기 → Unity 실행·진행 표시 → 결과 |
| `tools\Unity\K3iBatchBuild.cs` + `K3i.BatchBuild.Editor.asmdef` | Unity 안 빌드 함수. 사본에만 복사한다 |
| `settings.json` | 1_setup이 만든다. PC마다 경로가 달라 커밋하지 않는다 |
| `사용법.txt` | 사용자용 설명 |

### 실행 방식
- bat은 **ASCII만** 쓰고 CRLF로 끝낸다. 한글 메시지는 모두 ps1(UTF-8, BOM 없음)에 둔다.
- bat이 `[scriptblock]::Create([IO.File]::ReadAllText(경로, UTF8))`로 ps1을 읽어 실행한다.
  - Windows PowerShell 5.1이 BOM 없는 UTF-8을 ANSI로 잘못 읽는 문제를 피한다.
  - 실행 정책에도 걸리지 않는다.
- 이렇게 실행하면 `$PSScriptRoot`가 비어 있다. 그래서 bat이 환경 변수로 넘긴다: `BB_ROOT`(도구 폴더), `BB_REV`(리비전).
- Setup.ps1·Build.ps1은 맨 앞에서 Common.ps1을 같은 방식으로 dot-source한다.
- PowerShell 5.1 문법만 쓴다 (삼항 연산자, `??`, `&&` 없음).

### settings.json
```json
{
  "Original": "E:\\SVN\\MyProject\\MyProject",
  "SvnUrl": "http://svn-server/svn/MyProject/MyProject",
  "Target": "WebGL",
  "Mirror": "E:\\SVN\\MyProject_Web",
  "OutRoot": "E:\\Build",
  "Name": "MyProject-Web",
  "UnityPath": "",
  "WebGLCodeOptimization": "BuildTimes"
}
```
- `SvnUrl`: 원본 Unity 프로젝트 폴더의 URL이다. 사본은 이 URL만 받는다.
- `UnityPath`: Hub에서 Unity를 못 찾았을 때만 채운다. 비어 있으면 빌드 때마다 사본의 Unity 버전으로 찾는다.
- `Original`: 1_setup을 다시 실행할 때의 기본값과 체크아웃 게이지 어림에만 쓴다.
- 결과 폴더는 `<OutRoot>\<Name>-v<bundleVersion>-<yyMMdd>-r<리비전>`이다. Unity 로그는 `<사본>\Logs\BatchBuild-r<리비전>-<yyMMdd-HHmm>.log`에 남는다.

## 3. 동작

### 사본 준비 (SVN)
- `svn` 명령줄 도구가 PATH에 있어야 한다. TortoiseSVN은 설치할 때 "command line client tools"를 켜야 들어간다.
  - 없으면 1_setup·2_build가 시작하자마자 안내를 띄우고 멈춘다.
  - 이 검사가 없으면 `svn info`가 조용히 실패해서 "SVN 작업 사본이 아닙니다"로 잘못 보인다.
- **사본이 없을 때** (폴더가 없거나 비어 있음): `svn checkout <SvnUrl> <Mirror>`로 받는다.
- **사본이 있을 때**, 아래 순서로 맞춘다.
  1. `svn cleanup`: 지난번에 끊긴 작업을 정리한다.
  2. `svn revert -R`: 빌드 전용 사본이라 바뀐 파일은 버린다.
  3. `svn update --force`
  4. `svn revert -R`을 한 번 더: 사본 Unity가 만든 파일이 새로 커밋된 파일과 겹치면 서버 내용으로 맞춘다.
- 사본이 Unity에서 열려 있으면 멈춘다. `Temp\UnityLockfile`을 독점(FileShare None)으로 열 수 없으면 열려 있는 것이다.
- svn은 `cmd /c svn … --non-interactive > 임시파일 2>&1`로 실행하고, 그 파일을 따라 읽어 진행을 표시한다.
  - 출력 인코딩은 ANSI 코드 페이지다.
  - 파일로 쓰면 출력이 버퍼링되어 개수가 몇 KB씩 끊겨 올라간다.
- 체크아웃 게이지의 전체 수는 원본의 Assets·Packages·ProjectSettings 항목 수로 어림한다 (화면에 "약 N"으로 표시).

### 첫 임포트 (플랫폼 전환 없음)
- 처음 여는 사본은 `-buildTarget`으로 지정한 플랫폼으로 바로 임포트된다. 그래서 전환 단계가 아예 없다.
  - Unity 문서: `-buildTarget`은 프로젝트를 열기 전에 활성 대상을 정한다.
- 빌드 대상마다 사본이 하나씩 필요하다. Library가 플랫폼마다 따로 쌓이기 때문이다.
  - 기본 사본 위치는 `<원본 SVN 루트의 부모>\<프로젝트 폴더 이름>_<Web|Win|Android|iOS>`이다.
- 사본에서 처음 하는 플레이어 빌드는 셰이더 variant를 전부 새로 컴파일해서 오래 걸린다. 다음부터는 `Library\ShaderCache`를 다시 쓴다.

### 빌드 함수 주입과 "executeMethod class could not be found"
- Unity를 `-executeMethod 클래스.메서드`로 실행할 때 그 클래스가 로드된 어셈블리에 없으면, Unity는 `executeMethod class '…' could not be found`를 남기고 실패한다.
- 사본은 커밋된 파일만 받는다. 그래서 빌드 스크립트를 원본 프로젝트에 두는 방식이면, 그 스크립트를 커밋하지 않았을 때 이 오류가 난다.
- 이 도구는 `tools\Unity`의 파일을 사본의 `Assets\K3iBatchBuild\`에 직접 복사해서 이 문제를 없앤다.
  - 원본 프로젝트에는 아무것도 넣지 않는다.
  - 복사한 파일은 SVN에 올라가지 않은 파일로 남는다. `svn revert`·`update`는 이런 파일을 건드리지 않는다.
  - 내용이 다를 때만 복사한다. 같은 파일을 다시 쓰면 Unity가 매번 다시 컴파일한다.
  - editor 전용 asmdef를 같이 넣는다. 프로젝트에 Assets 루트를 덮는 런타임 asmdef가 있어도 빌드 함수가 플레이어 빌드에 섞이지 않게 하기 위해서다.
- 이 도구에서 이 오류가 나면 컴파일 오류부터 본다. 진행 표시가 화면에 `error CS` 목록을 보여 준다. 다음으로 사본에 `Assets\K3iBatchBuild`가 있는지 본다.
- 진입점: `K3i.BatchBuild.BatchBuild.Build`. 인자는 다음과 같다.
  - `-k3iTarget`: 기대하는 BuildTarget. 모듈이 없어 전환되지 않았으면 다른 플랫폼으로 빌드하지 않고 멈춘다.
  - `-k3iOut`: 결과 폴더
  - `-k3iWebGLCodeOptimization`
- 결과 판정: Unity 종료 코드가 0이고, 로그에 `[K3iBatchBuild] Succeeded: …` 줄이 있어야 성공이다. 실패하면 `[K3iBatchBuild] Failed: 이유` 줄이 남는다.
- 결과 경로:
  - WebGL·iOS: 폴더
  - Windows: 폴더 안 `<productName>.exe`
  - Android: 폴더 안 `.apk` (App Bundle 설정이면 `.aab`)
- 씬은 Build Settings에서 켜진 것만 쓴다.

### 빌드 옵션
- 압축, 엔진 코드 스트리핑, Managed Stripping 같은 Player Settings는 ProjectSettings에 있다. 원본에서 바꾸고 커밋하면 사본이 따라간다.
- WebGL Code Optimization(`UnityEditor.WebGL.UserBuildSettings.codeOptimization`)은 Library에 저장되어 따라가지 않는다.
  - 그래서 빌드할 때마다 `settings.json` 값으로 넣는다. 기본값은 BuildTimes다.
  - 리플렉션으로 설정한다. WebGL 확장 DLL을 참조하지 않아도 컴파일된다.
- Unity 6 Build Profiles 창의 기본 플랫폼 프로파일도 `Library/BuildProfiles`에 있어 따라가지 않는다.

### Unity 에디터 찾기
- 사본의 `ProjectSettings\ProjectVersion.txt`에서 `m_EditorVersion`을 읽는다.
- 아래 후보 중 Unity.exe 파일의 ProductVersion(`6000.3.10f1_해시`의 앞부분)이 같은 것을 쓴다.
  - Hub 기본 폴더 `Program Files\Unity\Hub\Editor\<버전>`
  - `%APPDATA%\UnityHub\secondaryInstallPath.json`에 적힌 폴더
  - Hub가 기억하는 `installedEditorBinaryMetadata.json`·`editors-v2.json`의 Unity.exe 경로
  - 설정의 `UnityPath`
- 모듈 설치 여부는 `Editor\Data\PlaybackEngines\<WebGLSupport|windowsstandalonesupport|AndroidPlayer|iOSSupport>` 폴더가 있는지로 본다.

### Unity 실행과 취소
- `Diagnostics.Process`로 실행하고 `HasExited`를 0.5초마다 본다.
  - `Start-Process -Wait`는 Unity가 띄운 하위 프로세스까지 기다리므로 쓰지 않는다.
- **Unity.exe는 GUI 프로그램이라 콘솔 Ctrl+C 신호를 받지 않는다.**
  - `[Console]::TreatControlCAsInput = $true`로 Ctrl+C를 키로 받는다.
  - 받으면 `taskkill /PID <pid> /T /F`로 하위 프로세스까지 끝낸다. 이번에 새로 생긴 결과 폴더는 지운다.
  - 창을 그냥 닫으면 Unity는 뒤에서 계속 빌드한다.
- 취소 여부는 반환값 대신 `$state.Cancelled`에 담는다. PowerShell 함수는 반환값에 다른 출력이 섞이기 쉽기 때문이다.

### 끝 알림
- 2_build가 끝나면 Windows 알림(토스트)을 띄운다. 콘솔이 다른 창에 가려 있어도 끝난 것을 알 수 있게 하기 위해서다.
  - 성공·실패·Ctrl+C 취소에 모두 띄운다. 실패에는 설정 오류(svn 없음, `settings.json` 없음)도 들어간다.
  - 제목: `빌드 완료 - <Name>`, `빌드 실패 - <Name>`, `빌드 취소 - <Name>`
    - 설정을 읽기 전에 실패하면 `<Name>` 자리에 도구 폴더 이름을 쓴다.
  - 본문은 두 줄까지 쓴다.
    - 성공: `r<리비전> -> <결과 폴더>`와 총 시간
    - 실패: 이유와 로그 경로
    - 취소: 취소 메시지
- 알림은 저절로 사라지지 않는다. "닫기"를 누를 때까지 화면에 남는다.
  - `scenario="reminder"`를 쓴 결과다. reminder는 버튼이 하나는 있어야 적용되므로 시스템 닫기 버튼(`activationType="system" arguments="dismiss"`)을 넣었다.
  - 포커스를 가져가지 않고, 빌드 창도 알림 때문에 기다리지 않는다.
  - 화면에는 한 번에 3개까지 뜬다.
- 알리지 않는 경우
  - 1_setup: 사용자가 대화형으로 답하는 중이다.
  - Watch-Process 밖에서 누른 Ctrl+C: 몇 초짜리 구간이다(`svn cleanup`·`revert`, 단계 사이). 이때는 PowerShell 기본 동작대로 스크립트가 바로 끝난다.
- 구현 (`Common.ps1`의 `Show-Notice`, `Stop-WithError`, `Stop-Cancelled`)
  - Windows PowerShell 5.1에서 WinRT `ToastNotificationManager`를 바로 부른다. 추가 모듈이 필요 없다.
  - 토스트는 시작 메뉴에 등록된 앱 ID로만 뜬다. 그래서 Windows PowerShell의 앱 ID `{1AC14E77-…}\WindowsPowerShell\v1.0\powershell.exe`를 빌려 쓴다. 알림의 앱 이름이 "Windows PowerShell"로 나오는 이유다.
  - 알릴지 말지는 `$NoticeName`으로 정한다. Build.ps1이 맨 앞에서 채운다. 1_setup은 비워 두므로 알리지 않는다.
  - 알림이 실패해도 빌드 결과에는 영향이 없다. 콘솔에 한 줄만 남긴다.
- 메시지 상자(MessageBox)는 쓰지 않는다. 다른 작업을 하던 중에 포커스를 빼앗기 때문이다.

## 4. 진행 표시

### 표시 칸 (창 아래 5줄을 제자리에서 고쳐 쓴다)
1. `경과 mm:ss | 단계 | (파일 N개 / 임포트 N개)`
2. `셰이더 N개 | 패스 N | variant 컴파일 N | 캐시에서 N`
3. 게이지: 막대만 배경색(DarkGreen·DarkGray)을 쓰고, 옆에 `NN%  done/total`
4. 세부 내용 (DarkGray)
5. `Ctrl+C: 취소` (줄바꿈 없음)

- 단계가 바뀔 때마다 칸 위에 `mm:ss  단계` 기록 줄을 쌓는다.
- 콘솔 주의점:
  - 한글(CJK)은 2칸이다. 칸 수로 자르고 채운다 (`Get-CharWidth`, `Format-Cell`).
  - 고쳐 쓰는 칸에는 `·`처럼 폭이 애매한 문자를 쓰지 않는다.
  - 마지막 줄은 줄바꿈 없이 끝낸다. 그래야 화면 맨 아래에서 다시 그려도 밀려 올라가지 않는다.

### Unity 6.3 배치 로그 형식 (실제 로그 기준)
```
Compiling shader "Universal Render Pipeline/Lit"
  Pass Copy (vp, gles3) finished in 0.08 seconds. Local cache hits 0 (...), remote cache hits 0 (...), compiled 2 variants (...), skipped 0 variants.
    [514s] 812 / 1344 variants ready          <- 큰 패스는 1분쯤마다
[857/803    0s] BuildPlayerDataGenerator ...  <- Bee 단계 (전체 수가 도중에 늘어 넘기도 한다)
DisplayProgressbar: Compiling Scripts
Start importing <경로> using Guid(...)
Build Finished, Result: Success.
```
- `Access token is unavailable` 같은 라이선스 줄은 무해한 잡음이다. 실패 원인으로 보여 주지 않는다.

### 코드 빌드(IL2CPP·WebAssembly) 단계
- 이 단계는 Unity 로그에 거의 남지 않는다. 대신 Bee가 사본의 `Library\Bee\tundra.log.json`에 한 줄씩 쓴다.
  - `{"msg":"init","dagFile":"Library/Bee/Player….dag"}`: Bee가 실행될 때마다 파일을 새로 쓴다. dagFile 이름에 Player가 들어 있으면 플레이어 빌드다.
  - `{"msg":"noderesult","processed_node_count":700,"number_of_nodes_ever_queued":731,"annotation":"…"}`: 게이지로 쓴다.
- Bee가 쓰고 있는 파일이라 열어 둔 채로 두지 않는다. 읽을 때마다 열고 바로 닫는다. 시작할 때 지난 빌드의 내용은 건너뛴다.

## 5. 테스트

확인함
- 1_setup: 미리 정한 답을 넣어 끝까지 실행했다.
  - 없는 경로, 따옴표 붙은 경로, SVN 루트 입력(하위 Unity 프로젝트를 자동으로 찾음), 범위 밖 번호, 원본 SVN 사본 안의 사본 경로가 모두 걸러졌다.
  - 이미 있는 사본을 알아봤고, 아직 없는 사본 경로도 받아들였다. 다시 실행하면 저장된 값이 기본값으로 나왔다.
- Unity 찾기와 모듈 확인: 설치된 버전은 찾았고, 설치되지 않은 버전은 빈 값이었다.
- SVN 경로(체크아웃, 업데이트, Unity 프로젝트가 아닐 때 멈춤): 별도의 테스트 환경에서 테스트했음.
- 빌드 함수: 프로젝트의 에디터 참조로 단독 컴파일했다. 오류 없음.
- 진행 표시, 로그 해석, Bee 게이지, Ctrl+C 취소: 별도의 테스트 환경에서 테스트했음.
- 끝 알림 (2026-12-17). 아래 경우에 제목·본문이 맞게 떴다.
  - 성공 알림
  - 실제 Build.ps1에서 난 실패
    - `settings.json` 없음: 도구 폴더 이름으로 떴다.
    - 사본 위치에 SVN 사본이 아닌 파일이 있음
  - SVN 체크아웃 중 Ctrl+C 취소: svn 프로세스도 남지 않았다.
  - 모든 알림이 reminder·닫기 버튼으로 등록됐다. 35초 뒤에도 화면에 남아 있었다.
  - 알림을 띄운 뒤 기다리지 않고 바로 끝났다.
  - 실제 Unity 빌드가 끝나는 경로와 Unity 빌드 중 취소는 아직 안 봤다. 같은 함수를 같은 인자 형식으로 부르는 것으로 확인했다.

아직 안 함
- 빈 위치에서 사본을 새로 만드는 경로 (체크아웃 → 첫 임포트 → 빌드)
- Windows·Android·iOS 대상. Android는 SDK·키스토어 설정에 따라 실패할 수 있다.

### 시험 방법
- **1_setup**
  - `Read-Host`를 전역 함수로 덮어써서 미리 정한 답을 큐에서 꺼내게 한다.
  - `BB_ROOT`는 도구 폴더의 **복사본**을 가리키게 해서, 진짜 `settings.json`을 건드리지 않는다.
- **2_build의 SVN 경로**
  - `settings.json`이 작은 비 Unity SVN 폴더와 임시 사본 경로를 가리키게 한다.
  - `Start-Process powershell.exe -WindowStyle Hidden -Wait`로 새 콘솔을 띄우고, 그 안에서 `Start-Transcript`를 켠 뒤 Build.ps1을 실행한다.
  - 진행 칸이 콘솔 API를 쓰기 때문에 출력을 리디렉션하면 동작하지 않는다.
- **표시 칸**
  - Build.ps1의 함수 정의만 AST로 뽑아 숨긴 콘솔에서 불러온다.
  - 실제 Unity 로그 줄을 `Read-LogLine`에 넣고 `Show-Status`를 부른다.
  - `$Host.UI.RawUI.GetBufferContents`로 화면 버퍼를 떠서 글자와 배경색을 확인한다.
- **끝 알림**
  - 2_build.bat과 같은 실행 줄로 `powershell.exe`를 숨긴 콘솔로 띄운다. 실제 Build.ps1은 도구 폴더 복사본에서 실행한다.
  - 끝난 뒤 `ToastNotificationManager.History.GetHistory(<앱 ID>)`로 새로 생긴 알림의 `<text>`·`scenario`·`<action>`을 읽어 확인한다.
  - 취소 경로
    - `SvnUrl`을 닿지 않는 문서용 IP(`http://192.0.2.1/...`)로 두어, svn이 연결을 기다리게 한다.
    - 그동안 별도 프로세스가 빌드 창 콘솔에 `AttachConsole`하고 `WriteConsoleInput`으로 Ctrl+C 키를 넣는다.
  - 남아 있는지는 35초 뒤 화면 오른쪽을 캡처해 본다.
  - 기록이 전부 테스트 알림일 때만 `History.Clear(<앱 ID>)`로 지운다.
- **빌드 함수 컴파일**
  - 원본의 `Library/Bee/artifacts/*.dag/Assembly-CSharp-Editor.rsp`를 복사한다.
  - `.cs`·`-refout:`·`-analyzer:`·`-generatedfilesout:`·`-additionalfile:` 줄을 빼고, `-out:`을 임시 폴더로 바꾼 뒤 `K3iBatchBuild.cs`를 더한다.
  - `dotnet <SDK>/Roslyn/bincore/csc.dll -nologo @복사본.rsp`로 컴파일한다.
