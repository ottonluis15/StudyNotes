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

// Garante que plugins Android antigos (ex.: desktop_drop com compileSdk 33)
// usem o mesmo compileSdk do módulo :app (>= 36), evitando falha em
// checkReleaseAarMetadata com dependências AndroidX modernas.
subprojects {
    if (name != "app") {
        afterEvaluate {
            val androidExt = extensions.findByName("android") ?: return@afterEvaluate
            val appExt = rootProject.findProject(":app")?.extensions?.findByName("android")
            val appCompileSdk = appExt?.let { ext ->
                runCatching {
                    ext.javaClass.getMethod("getCompileSdk").invoke(ext) as? Int
                }.getOrNull()
            }
            val targetSdk = maxOf(appCompileSdk ?: 36, 36)
            val currentSdk = runCatching {
                androidExt.javaClass.getMethod("getCompileSdk").invoke(androidExt) as? Int
            }.getOrNull() ?: runCatching {
                val raw = androidExt.javaClass
                    .getMethod("getCompileSdkVersion")
                    .invoke(androidExt) as? String
                raw?.removePrefix("android-")?.toIntOrNull()
            }.getOrNull()

            if (currentSdk == null || currentSdk < targetSdk) {
                runCatching {
                    androidExt.javaClass
                        .getMethod("setCompileSdk", Int::class.javaObjectType)
                        .invoke(androidExt, targetSdk)
                }.onFailure {
                    runCatching {
                        androidExt.javaClass
                            .getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                            .invoke(androidExt, targetSdk)
                    }
                }
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
