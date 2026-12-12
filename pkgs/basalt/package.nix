# Basalt (github:jesdga95/basalt) built from source for one model family and one GPU.
# Adapted from github:baileylu121/invariant's modules/programs/_llama-swap/_basalt.nix.
#
# `basalt serve` finds its root from its own path (the folder above bin/) and runs
# `<root>/.venv/bin/python -m serve.server`, so $out mirrors the source tree's layout.
{
  lib,
  src,
  cudaPackages,
  cmake,
  ninja,
  autoAddDriverRunpath,
  patchelf,
  python3,
  # Models compiled in (cmake/models.cmake names them); one keeps the build short.
  models ? [ "qwen4exp" ],
  # RTX 50-series is 12.0, DGX Spark / GB10 is 12.1.
  cudaArch ? "120",
}:
let
  version = lib.pipe (builtins.readFile "${src}/CMakeLists.txt") [
    (builtins.match ".*project\\(basalt VERSION ([0-9.]+).*")
    builtins.head
  ];

  # pyproject.toml's dependencies; uv.lock pins exact versions, nixpkgs' are close enough.
  python = python3.withPackages (
    ps: with ps; [
      numpy
      jinja2
      markupsafe
      regex
      pyyaml
      tqdm
      pillow
      pypdf
      psutil
    ]
  );
in
cudaPackages.backendStdenv.mkDerivation {
  pname = "basalt";
  inherit version src;

  nativeBuildInputs = [
    cmake
    ninja
    cudaPackages.cuda_nvcc
    autoAddDriverRunpath
    patchelf
  ];

  buildInputs = with cudaPackages; [
    cuda_cudart
    (cudaPackages.cccl or cuda_cccl)
    libcublas
    cuda_nvml_dev
  ];

  cmakeFlags = [
    (lib.cmakeFeature "CMAKE_BUILD_TYPE" "Release")
    (lib.cmakeFeature "BASALT_MODELS" (lib.concatStringsSep ";" models))
    (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" cudaArch)
    # No uv / .venv in the source tree: the Python env is linked in below.
    (lib.cmakeBool "BASALT_PYTHON_ENV" false)
    # cuBLAS is dlopen'd; its folder goes on the RUNPATH in postFixup instead.
    (lib.cmakeBool "BASALT_CUDA_RUNPATH" false)
  ];

  # The server checks its packages against uv.lock's exact pins at start; nixpkgs' versions differ
  # by a patch release or so, so only a missing package is refused.
  postPatch = ''
    substituteInPlace serve/doctor.py \
      --replace-fail "elif version and have != version:" "elif False:"
  '';

  ninjaFlags = [
    "basalt"
    "basalt-bench"
  ];

  # The programs are written to <source>/bin, not the build folder.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/.venv/bin
    install -Dm755 ../bin/basalt ../bin/basalt-bench -t $out/bin
    cp -r ../serve ../data ../tools ../uv.lock ../pyproject.toml $out/
    ln -s ${python}/bin/python3 $out/.venv/bin/python
    runHook postInstall
  '';

  # After fixup's RUNPATH shrinking, which would drop a folder nothing is linked against.
  postFixup = ''
    for p in $out/bin/basalt $out/bin/basalt-bench; do
      patchelf --add-rpath ${lib.getLib cudaPackages.libcublas}/lib "$p"
    done
  '';

  passthru = { inherit python; };

  meta = {
    description = "Local LLM inference engine for NVIDIA Blackwell";
    homepage = "https://github.com/jesdga95/basalt";
    license = lib.licenses.mit;
    mainProgram = "basalt";
    platforms = [ "x86_64-linux" ];
  };
}
