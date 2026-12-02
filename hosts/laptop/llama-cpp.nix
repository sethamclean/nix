{ config, pkgs, ... }:
# Local LLM inference on the Ubuntu laptop: upstream llama.cpp CUDA release binaries for
# the RTX PRO 1000 (Blackwell laptop, 8 GB VRAM).
#
# Ubuntu has glibc and the NVIDIA driver, so the unpatched upstream binaries run as they
# are and load the host's libcuda.so.1 from /usr/lib/x86_64-linux-gnu. They carry no
# nix-ld or driver shim. The CUDA 12.8 build is used because it supports Blackwell
# (sm_120) and runs on any driver from CUDA 12.8 up. The 13.5 build needs a newer driver
# than the host's 595 (CUDA 13.2). The cudart bundle supplies libcudart and libcublas.
# To update: change `tag`, then set each hash to the output of
#   nix store prefetch-file <url>
let
  # Router mode serves every GGUF in this directory, loading one on request.
  modelsDir = "${config.xdg.dataHome}/llama-cpp/models";

  tag = "b12912";
  base = "https://github.com/ggml-org/llama.cpp/releases/download/${tag}";

  llamaCpp = pkgs.stdenvNoCC.mkDerivation {
    pname = "llama-cpp-cuda-prebuilt";
    version = tag;

    srcs = [
      (pkgs.fetchurl {
        url = "${base}/llama-${tag}-bin-ubuntu-cuda-12.8-x64.tar.gz";
        hash = "sha256-oq4yKMN/7WHBF7TqJi27DkHRPZitt1ETDn19OA4Yoio=";
      })
      (pkgs.fetchurl {
        url = "${base}/cudart-llama-${tag}-bin-ubuntu-cuda-12.8-x64.tar.gz";
        hash = "sha256-sUeRlGF5ENJulJqFggwDibgRUZ485wAC2Ac740ehrao=";
      })
    ];

    dontUnpack = true;
    # Patching or stripping would break the binaries' $ORIGIN library lookup.
    dontFixup = true;

    # The binaries find their libraries next to themselves ($ORIGIN), so keep all files
    # in one directory and link only the executables into bin/. The kernel resolves the
    # link to the real path, so $ORIGIN still points at libexec.
    installPhase = ''
      runHook preInstall
      mkdir -p $out/libexec/llama-cpp $out/bin
      for src in $srcs; do
        tar -xzf "$src" --strip-components=1 -C $out/libexec/llama-cpp
      done
      for exe in $out/libexec/llama-cpp/llama-* $out/libexec/llama-cpp/ggml-rpc-server; do
        [ -x "$exe" ] && [ ! -d "$exe" ] && ln -s "$exe" $out/bin/$(basename "$exe")
      done
      runHook postInstall
    '';

    meta = {
      description = "llama.cpp upstream CUDA 12.8 release binaries for Ubuntu x86_64";
      homepage = "https://github.com/ggml-org/llama.cpp";
      license = pkgs.lib.licenses.mit;
      platforms = [ "x86_64-linux" ];
      mainProgram = "llama-server";
    };
  };
in
{
  home.packages = [ llamaCpp ];

  # OpenAI-compatible API on localhost only. The server sleeps after 5 idle minutes to
  # free the GPU and RAM, then reloads the model on the next request. Router mode loads
  # one model at a time, so the 8 GB GPU and 30 GB RAM are never asked for two.
  systemd.user.services.llama-server = {
    Unit.Description = "llama.cpp server (CUDA, router mode)";
    Install.WantedBy = [ "default.target" ];
    Service = {
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${modelsDir}";
      ExecStart = builtins.concatStringsSep " " [
        "${llamaCpp}/bin/llama-server"
        "--host 127.0.0.1"
        "--port 9931"
        "--models-dir ${modelsDir}"
        "--models-max 1"
        "--sleep-idle-seconds 300"
        "--jinja"
        # One slot, so the whole context serves one agent instead of four.
        "--parallel 1"
        "--ctx-size 16384"
        "--flash-attn on"
        "--gpu-layers 99"
        # Experts of the first 30 layers stay in RAM; the rest fit the 8 GB GPU
        # (llama-bench: 24 runs out of VRAM, 30 is the fastest that fits).
        "--n-cpu-moe 30"
        # Skip the long reasoning trace: at 12 tokens/s it dominates response time.
        "--chat-template-kwargs '{\"enable_thinking\":false}'"
      ];
      Restart = "on-failure";
      RestartSec = "10s";
    };
  };
}
