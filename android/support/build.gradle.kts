plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.compose)
    `maven-publish`
    signing
}

val supportVersion = providers.gradleProperty("supportVersion").get()

group = "ai.medgan"
version = supportVersion

android {
    namespace = "ai.medgan.support"
    // Compose 1.13 requires API 37.1 (a minor SDK release).
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
        buildConfigField("String", "SDK_VERSION", "\"$supportVersion\"")
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }

    publishing {
        singleVariant("release") {
            withSourcesJar()
        }
    }
}

kotlin {
    jvmToolchain(17)
    explicitApi()
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.webkit)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.foundation)

    testImplementation(libs.junit)
    // android.jar's org.json is a stub in unit tests; the real one checks the encoding.
    testImplementation(libs.org.json)
}

// Maven Central (docs/PUBLISHING.md): `gradle :support:centralBundle` writes the signed upload zip.
// The GPG key stays on the releaser's machine; nothing about it is in the repository.
val publicRepoUrl = providers.gradleProperty("publicRepoUrl")
    .getOrElse("https://github.com/medgan-ai/medgan-support-sdks")
val stagingDir = layout.buildDirectory.dir("central-staging")

// Central requires a javadoc jar; a placeholder with the licence and README is accepted.
val javadocJar = tasks.register<Jar>("javadocJar") {
    archiveClassifier.set("javadoc")
    from(rootProject.file("../README.md"), rootProject.file("../LICENSE"))
}

afterEvaluate {
    publishing {
        publications {
            create<MavenPublication>("release") {
                groupId = "ai.medgan"
                artifactId = "support"
                version = supportVersion
                from(components["release"])
                artifact(javadocJar)
                pom {
                    name.set("MedGAN Support")
                    description.set("The MedGAN Support chat (the website widget's page) in an Android WebView.")
                    url.set(publicRepoUrl)
                    licenses {
                        license {
                            name.set("MedGAN proprietary licence")
                            url.set("$publicRepoUrl/blob/main/LICENSE")
                        }
                    }
                    developers {
                        developer {
                            name.set("MedGAN")
                            email.set("apps@medgan.ai")
                            organization.set("MedGAN")
                            organizationUrl.set("https://medgan.ai")
                        }
                    }
                    scm {
                        url.set(publicRepoUrl)
                        connection.set("scm:git:$publicRepoUrl.git")
                    }
                }
            }
        }
        repositories {
            maven {
                name = "centralStaging"
                url = uri(stagingDir)
            }
        }
    }
    signing {
        setRequired { providers.gradleProperty("signing.gnupg.keyName").isPresent }
        if (providers.gradleProperty("signing.gnupg.keyName").isPresent) {
            useGpgCmd()
            sign(publishing.publications["release"])
        }
    }
}

val cleanStaging = tasks.register<Delete>("cleanCentralStaging") { delete(stagingDir) }
tasks.withType<PublishToMavenRepository>().configureEach { dependsOn(cleanStaging) }

tasks.register<Zip>("centralBundle") {
    dependsOn("publishReleasePublicationToCentralStagingRepository")
    from(stagingDir) { exclude("**/maven-metadata.xml*", "**/*.asc.md5", "**/*.asc.sha1", "**/*.asc.sha256", "**/*.asc.sha512") }
    archiveFileName.set("medgan-support-$supportVersion-central.zip")
    destinationDirectory.set(layout.buildDirectory.dir("central"))
}
