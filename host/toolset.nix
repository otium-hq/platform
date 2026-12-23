# What the repos' CI jobs call on the tower's shell runner: uv (which downloads each repo's pinned Python),
# node, JDK 21 and the Android SDK for the app repos, ansible for platform's own check, docker, rustup with the
# cargo subcommands the Rust repos call, probe-rs for the ESP32 board, the simulation and EDA tools, and the
# libraries nix-ld gives downloaded binaries (uv's wheels, Playwright's Chromium, rustup's toolchains).
pkgs:
let
  android = pkgs.androidenv.composeAndroidPackages {
    platformVersions = [ "33" "34" "35" "37.0" "37.2" ];
    buildToolsVersions = [ "34.0.0" "35.0.0" "36.0.0" ];
    includeNDK = true;
    ndkVersions = [ "26.1.10909125" ];
    cmakeVersions = [ "3.22.1" ];
    # Reason: the React Native repos' Detox tests boot an AVD of this image, as today's runner does
    includeEmulator = true;
    includeSystemImages = true;
    systemImageTypes = [ "google_apis_playstore" ];
    abiVersions = [ "x86_64" ];
  };
in
{
  packages = with pkgs; [
    bash coreutils findutils gnugrep gnused gawk diffutils patch which file procps
    gnutar gzip xz zstd zip unzip
    git git-lfs openssh curl wget jq rsync openssl
    gnumake gcc pkg-config
    docker glab
    uv python3 ansible nodejs_24 bun pipx semgrep
    jdk21 android.androidsdk gradle
    rustup cmake (callPackage ./cargo-cmd.nix { }) cargo-audit cargo-nextest cargo-tarpaulin cargo-udeps probe-rs-tools
    awscli2 kubectl
    kicad-small gmsh calculix-ccx ngspice librsvg graphviz
    qemu_kvm xorriso
  ];
  # Reason: bpy, VTK and gmsh wheels want X11, GL and gmsh's FLTK libraries; Playwright's Chromium wants the
  # GTK/NSS stack. nix-ld adds these to its own base set
  ldLibraries = with pkgs; [
    libx11 libxi libxfixes libxrender libxext libxcomposite libxdamage libxrandr libxcb libxkbcommon libxshmfence
    libsm libice libxt libxcursor libxft libxinerama fontconfig
    libGL libGLU libgbm libdrm
    glib nss nspr atk at-spi2-atk at-spi2-core cups dbus expat alsa-lib pango cairo
  ];
  env = rec {
    JAVA_HOME = pkgs.jdk21.home;
    ANDROID_HOME = "${android.androidsdk}/libexec/android-sdk";
    ANDROID_SDK_ROOT = ANDROID_HOME;
    # Reason: Debian's -dev packages, which Rust build scripts (openssl-sys) and Python source builds find
    # (each in lib/pkgconfig or share/pkgconfig: zlib uses the latter)
    PKG_CONFIG_PATH = with pkgs.lib; concatMapStringsSep ":" (p: "${getDev p}/lib/pkgconfig:${getDev p}/share/pkgconfig")
      (with pkgs; [ openssl systemd libpq sqlite zlib libffi ]);
    # Reason: uv's standalone Pythons look for CAs only where Debian keeps them; this is NixOS's system bundle
    SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
    # Reason: SKiDL looks parts up through its default tool, KiCad 9, which finds the libraries only here
    KICAD9_SYMBOL_DIR = "${pkgs.kicad-small.passthru.libraries.symbols}/share/kicad/symbols";
  };
}
