allprojects {
    repositories {
        maven { url = uri("https://storage.flutter-io.cn/download.flutter.io") }
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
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
    afterEvaluate {
        val androidExtension = extensions.findByName("android")
        if (androidExtension != null) {
            runCatching {
                androidExtension.javaClass
                    .getMethod("setBuildToolsVersion", String::class.java)
                    .invoke(androidExtension, "36.1.0")
            }
            // Some older plugins still ask for platform 34; only 35/36 are
            // installed, so lift every Android subproject to 36.
            androidExtension.javaClass.methods
                .filter { it.name == "setCompileSdkVersion" || it.name == "setCompileSdk" }
                .filter { it.parameterTypes.size == 1 }
                .forEach { method ->
                    runCatching { method.invoke(androidExtension, 36) }
                }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

// file_picker 11.0.3 detects AGP 9 and assumes built-in Kotlin is enabled, but
// Flutter's template sets android.builtInKotlin=false. Apply KGP ourselves so
// its src/main/kotlin sources are compiled instead of failing Java compilation.
subprojects {
    if (name == "file_picker") {
        pluginManager.apply("org.jetbrains.kotlin.android")
        afterEvaluate {
            val kotlinExtension = extensions.findByName("kotlin") ?: return@afterEvaluate
            runCatching {
                val options = kotlinExtension.javaClass.getMethod("getKotlinOptions").invoke(kotlinExtension)
                options.javaClass.getMethod("setJvmTarget", String::class.java).invoke(options, "17")
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
