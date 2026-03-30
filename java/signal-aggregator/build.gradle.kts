plugins {
    java
    application
    id("com.gradleup.shadow") version "8.3.6"
}

group = "io.temporal.examples"
version = "1.0-SNAPSHOT"

java {
    sourceCompatibility = JavaVersion.VERSION_21
    targetCompatibility = JavaVersion.VERSION_21
}

repositories {
    mavenCentral()
}

val temporalVersion = "1.25.2"
val micrometerVersion = "1.12.5"

dependencies {
    implementation("io.temporal:temporal-sdk:$temporalVersion")
    implementation("io.micrometer:micrometer-registry-prometheus:$micrometerVersion")
    implementation("ch.qos.logback:logback-classic:1.4.14")
}

application {
    mainClass.set("io.temporal.examples.signalaggregator.Main")
}

tasks.shadowJar {
    archiveBaseName.set("signal-aggregator")
    archiveClassifier.set("")
    archiveVersion.set("")
    mergeServiceFiles()
}
