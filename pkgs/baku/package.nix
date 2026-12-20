{ lib
, stdenv
, fetchurl
, autoPatchelfHook
, zstd
, libX11
, libXext
, libSM
, libICE
, libGL
, libXt
, alsa-lib
, jack2
, libpulseaudio
, libdrm
, systemd
, ncurses
, level-zero
, libxrandr
, libxfixes
, libxi
, libxcursor
}:

let
  version = "0.6.1";
in
stdenv.mkDerivation {
  pname = "baku";
  inherit version;

  src = fetchurl {
    url = "https://github.com/anomalyco/baku/releases/download/v${version}/baku-${version}-linux-x64.tar.zst";
    hash = "sha256-GC06r3qTDj6a8+ZNVRPQN7nidWkbX8mc067EfEEygcM=";
  };

  sourceRoot = "baku-${version}-linux-x64";

  nativeBuildInputs = [
    autoPatchelfHook
    zstd
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    libX11
    libXext
    libSM
    libICE
    libGL
    libXt
    alsa-lib
    jack2
    libpulseaudio
    libdrm
    systemd
    ncurses
    level-zero
    libxrandr
    libxfixes
    libxi
    libxcursor
  ];

  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libsteam_api.so"
    "libamdhip64.so.7"
    "libcuda.so.1"
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -a bin lib skills LICENSE "$out/"
    runHook postInstall
  '';

  meta = {
    description = "Headless Blender for agents";
    homepage = "https://github.com/anomalyco/baku";
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "ba";
  };
}
