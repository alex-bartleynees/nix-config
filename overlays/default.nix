final: prev:
prev.lib.optionalAttrs (prev ? gamescope-polaris) {
  # nixpkgs' gamescope 3.17.1 links system wlroots_0_20 and dropped wlroots'
  # deps (libseat etc.), but gamescope master still builds its bundled
  # wlroots. Remove once Polaris adds them back.
  gamescope-polaris = prev.gamescope-polaris.overrideAttrs (old: {
    buildInputs = old.buildInputs ++ final.wlroots_0_19.buildInputs;
  });
}
