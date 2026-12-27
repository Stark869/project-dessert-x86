// Dessert Linux terminal (linux/terminal-app): CapivaOS's PcTerminal built with Gradle instead of Soong.
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "dessert-linux"
