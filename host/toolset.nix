# What OTIUM's CI jobs call on the tower's shell runner, as Debian had it: uv (which downloads the pinned
# Pythons), node, JDK 21 and the Android SDK for the app repos, ansible for platform's own check, docker.
pkgs:
let
  android = pkgs.androidenv.composeAndroidPackages {
    platformVersions = [ "33" "34" "35" "37.0" "37.2" ];
    buildToolsVersions = [ "34.0.0" "35.0.0" "36.0.0" ];
    includeNDK = true;
    ndkVersions = [ "26.1.10909125" ];
    cmakeVersions = [ "3.22.1" ];
    includeEmulator = false;
    includeSystemImages = false;
  };
in
{
  packages = with pkgs; [
    bash coreutils findutils gnugrep gnused gawk diffutils patch which file procps
    gnutar gzip xz zstd zip unzip
    git git-lfs openssh curl wget jq rsync openssl
    gnumake gcc
    docker glab
    uv python3 ansible nodejs_24 bun
    jdk21 android.androidsdk
  ];
  env = rec {
    JAVA_HOME = pkgs.jdk21.home;
    ANDROID_HOME = "${android.androidsdk}/libexec/android-sdk";
    ANDROID_SDK_ROOT = ANDROID_HOME;
  };
}
