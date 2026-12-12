final: prev:
{
  # NativeAOT binary dlopens ICU and OpenSSL at runtime, which autoPatchelf
  # can't see; add them to its RPATH.
  azure-mcp = prev.azure-mcp.overrideAttrs (old: {
    runtimeDependencies = (old.runtimeDependencies or [ ]) ++ [
      (final.lib.getLib final.icu)
      (final.lib.getLib final.openssl)
    ];
  });
}
// prev.lib.optionalAttrs (prev ? gamescope-polaris) {
  # nixpkgs' gamescope 3.17.1 links system wlroots_0_20 and dropped wlroots'
  # deps (libseat etc.), but gamescope master still builds its bundled
  # wlroots. Remove once Polaris adds them back.
  gamescope-polaris = prev.gamescope-polaris.overrideAttrs (old: {
    buildInputs = old.buildInputs ++ final.wlroots_0_19.buildInputs;
  });
}
