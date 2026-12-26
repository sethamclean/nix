{
  lib,
  stdenv,
  symlinkJoin,
  makeWrapper,
  moonlight-qt,
  mesa,
  intel-media-driver,
}:
# Moonlight for a Linux distribution other than NixOS. Nix programs cannot load the
# distribution's graphics drivers, so this points them at Mesa from nixpkgs (Intel and
# AMD GPUs; the proprietary NVIDIA driver is not covered).
symlinkJoin {
  name = "moonlight-non-nixos-${moonlight-qt.version}";
  paths = [ moonlight-qt ];
  nativeBuildInputs = [ makeWrapper ];
  postBuild = ''
    wrapProgram $out/bin/moonlight \
      --set LIBGL_DRIVERS_PATH ${mesa}/lib/dri \
      --set GBM_BACKENDS_PATH ${mesa}/lib/gbm \
      --set __EGL_VENDOR_LIBRARY_DIRS ${mesa}/share/glvnd/egl_vendor.d \
      --prefix LD_LIBRARY_PATH : ${mesa}/lib \
      --set LIBVA_DRIVERS_PATH ${
        lib.makeSearchPath "lib/dri" (
          [ mesa ] ++ lib.optional stdenv.hostPlatform.isx86_64 intel-media-driver
        )
      }
  '';
  meta = {
    inherit (moonlight-qt.meta) description homepage license;
    mainProgram = "moonlight";
    platforms = lib.platforms.linux;
  };
}
