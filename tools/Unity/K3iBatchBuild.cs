using System;
using System.IO;
using System.Linq;
using System.Reflection;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;

namespace K3i.BatchBuild
{
    /* 배치 빌드 진입점. BatchBuild 도구(2_build.bat)가 빌드 사본의 Assets/K3iBatchBuild에만 넣는다. 원본 프로젝트에는 넣지 않는다.
       Unity -batchmode -quit -projectPath <사본> -buildTarget <대상> -executeMethod K3i.BatchBuild.BatchBuild.Build
             -k3iTarget <BuildTarget 이름> -k3iOut <결과 폴더> [-k3iWebGLCodeOptimization BuildTimes]
       - 씬은 Build Settings(빌드 프로파일 창의 Scene List)에서 켜진 것
       - Windows·Android는 결과 폴더 안에 <productName>.exe / .apk(.aab)를 만든다
       - 끝에 "[K3iBatchBuild] Succeeded: ..." 또는 "[K3iBatchBuild] Failed: ..." 한 줄을 남긴다. 도구가 이 줄을 읽는다
       - Unity 버전마다 다른 설정(WebGL Code Optimization)은 리플렉션으로 건드려, 없는 버전에서도 컴파일된다 */
    public static class BatchBuild
    {
        private const string Tag = "[K3iBatchBuild]";

        public static void Build()
        {
            if (!Application.isBatchMode)
            {
                Debug.LogError($"{Tag} 배치 모드 전용입니다. 에디터에서는 쓰지 않습니다.");
                return;
            }

            BuildTarget target = EditorUserBuildSettings.activeBuildTarget;
            string expected = Arg("-k3iTarget");
            if (!string.IsNullOrEmpty(expected) && target.ToString() != expected)
            {
                Fail($"빌드 대상을 {expected}(으)로 바꾸지 못했습니다 (지금 {target}). Unity에 해당 빌드 모듈이 설치돼 있는지 확인하세요.");
                return;
            }

            string outDir = Arg("-k3iOut");
            if (string.IsNullOrEmpty(outDir))
            {
                Fail("-k3iOut 인자(결과 폴더)가 없습니다.");
                return;
            }

            string[] scenes = EditorBuildSettings.scenes.Where(s => s.enabled).Select(s => s.path).ToArray();
            if (scenes.Length == 0)
            {
                Fail("Build Settings에 켜진 씬이 없습니다.");
                return;
            }

            if (target == BuildTarget.WebGL)
                SetWebGLCodeOptimization(Arg("-k3iWebGLCodeOptimization"));

            var options = new BuildPlayerOptions
            {
                scenes = scenes,
                locationPathName = OutputPath(target, outDir),
                target = target,
                targetGroup = BuildPipeline.GetBuildTargetGroup(target),
                options = BuildOptions.None,
            };
            BuildSummary summary = BuildPipeline.BuildPlayer(options).summary;
            string detail = $"{options.locationPathName} (씬 {scenes.Length}개, {summary.totalSize / 1048576} MB, {summary.totalTime:hh\\:mm\\:ss})";
            if (summary.result == BuildResult.Succeeded)
                Debug.Log($"{Tag} Succeeded: {detail}");
            else
                Fail($"빌드 결과 {summary.result}, 오류 {summary.totalErrors}개");
        }

        /// <summary>대상마다 BuildPlayer에 넘길 경로. 폴더로 나오는 대상은 폴더, 파일로 나오는 대상은 폴더 안 파일</summary>
        private static string OutputPath(BuildTarget target, string outDir)
        {
            string name = string.Join("_", PlayerSettings.productName.Split(Path.GetInvalidFileNameChars()));
            switch (target)
            {
                case BuildTarget.StandaloneWindows:
                case BuildTarget.StandaloneWindows64:
                    return Path.Combine(outDir, name + ".exe");
                case BuildTarget.Android:
                    return Path.Combine(outDir, name + (EditorUserBuildSettings.buildAppBundle ? ".aab" : ".apk"));
                default:
                    return outDir;
            }
        }

        /// <summary>WebGL Code Optimization (Unity 6: UnityEditor.WebGL.UserBuildSettings.codeOptimization). Library에 저장되는 값이라 사본마다 따로 정한다</summary>
        private static void SetWebGLCodeOptimization(string value)
        {
            if (string.IsNullOrEmpty(value))
                return;
            PropertyInfo property = AppDomain.CurrentDomain.GetAssemblies()
                .Select(a => a.GetType("UnityEditor.WebGL.UserBuildSettings", false))
                .Where(t => t != null)
                .Select(t => t.GetProperty("codeOptimization", BindingFlags.Public | BindingFlags.Static))
                .FirstOrDefault(p => p != null);
            if (property == null)
            {
                Debug.LogWarning($"{Tag} 이 Unity에는 WebGL Code Optimization 설정이 없어 건너뜁니다.");
                return;
            }
            property.SetValue(null, Enum.Parse(property.PropertyType, value));
            Debug.Log($"{Tag} WebGL Code Optimization = {value}");
        }

        private static string Arg(string name)
        {
            string[] args = Environment.GetCommandLineArgs();
            int index = Array.IndexOf(args, name);
            return index >= 0 && index + 1 < args.Length ? args[index + 1] : null;
        }

        private static void Fail(string message)
        {
            Debug.LogError($"{Tag} Failed: {message}");
            EditorApplication.Exit(1);
        }
    }
}
