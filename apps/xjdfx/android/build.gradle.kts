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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// Flutter integration_test declares dynamic 1.2+ and 3.3+ selectors.
// Resolve those selectors reproducibly, without changing other callers.
subprojects {
    configurations.configureEach {
        resolutionStrategy.eachDependency {
            when (requested.toString()) {
                "androidx.test:runner:1.2+", "androidx.test:rules:1.2+" -> useVersion("1.2.0")
                "androidx.test.espresso:espresso-core:3.3+" -> useVersion("3.3.0")
            }
        }
    }
}
