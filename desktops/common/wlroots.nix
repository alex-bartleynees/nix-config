{ pkgs, ... }: {
  # Packages specific to wlroots-based desktop environments (Sway, River, etc.)
  environment.systemPackages = with pkgs;
    [
      # Universal Wayland Session Manager (wlroots compositors)
      uwsm
    ];
}
