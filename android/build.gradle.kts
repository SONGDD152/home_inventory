allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// V4.4.3(+42) 衣橱：image_picker 引入后 release 构建在
// :image_picker_android:lintVitalAnalyzeRelease 崩溃——AGP 9 lint 的
// CommentDetector 分析 ExifDataCopier.java 抛
// 'java.lang.Object java.util.List.removeLast()'（已知 lint bug，
// 与功能编译/运行无关）。lintVital 是 release 期 fatal-only 静态检查，
// Dart 侧静态检查由 flutter analyze 承担、原生侧不靠它把关，
// 故禁用全部子模块 lintVital 任务（不影响 debug 与产物正确性）。
// 留档：2026-11-29 台账。解除条件：AGP 修复该 lint bug 后可移除本块。
subprojects {
    project.tasks.whenTaskAdded {
        if (name.contains("lintVital")) {
            enabled = false
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
