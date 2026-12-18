{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  cudaPackages,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "rustingstrata";
  version = "1.8.6";

  src = fetchurl {
    url = "https://github.com/RustingStudio/RustingStrata/releases/download/v${finalAttrs.version}/rustingstrata-linux-x86_64";
    hash = "sha256-zsLJeeW+/T8T0zLuDQRN/Qqa+4K4mjOIp2+dhmDWG5Q=";
  };

  nativeBuildInputs = [ makeWrapper ];

  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/libexec $out/bin
    install -m755 $src $out/libexec/rustingstrata
    # The binary dlopen()s CUDA NVRTC at runtime; expose it via LD_LIBRARY_PATH.
    makeWrapper $out/libexec/rustingstrata $out/bin/rustingstrata \
      --prefix LD_LIBRARY_PATH ":" "${lib.makeLibraryPath (lib.filter (p: p != null) [ cudaPackages.cudatoolkit cudaPackages.cuda_nvrtc ])}"
    runHook postInstall
  '';

  meta = {
    description = "RustingStudio Strata, a pure-Rust GGUF inference server";
    homepage = "https://github.com/RustingStudio/RustingStrata";
    mainProgram = "rustingstrata";
  };
})
