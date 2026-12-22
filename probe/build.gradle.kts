plugins {
    id("org.jetbrains.kotlin.jvm")
    application
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

application {
    mainClass.set("com.z50iiconnect.probe.MainKt")
}

dependencies {
    implementation(project(":ptp-core"))
}

tasks.register<JavaExec>("demoProbe") {
    group = "verification"
    description = "Runs the PTP/IP client against the built-in demo camera on localhost."
    classpath = sourceSets.main.get().runtimeClasspath
    mainClass.set("com.z50iiconnect.probe.MainKt")
    args("--demo")
}