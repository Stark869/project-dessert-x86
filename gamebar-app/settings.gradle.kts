// Dessert Game Bar (gamebar-app): CapivaOS's PcKeyMapper plus a floating bar, built with Gradle instead of Soong.
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "dessert-gamebar"
