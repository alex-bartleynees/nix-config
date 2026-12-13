{
  nixosConfig =
    { pkgs, ... }:
    {
      services.displayManager.sddm = {
        enable = true;
        wayland.enable = true;
      };
      services.desktopManager.plasma6.enable = true;

      services.upower.enable = true;
      services.accounts-daemon.enable = true;

      programs.nm-applet.enable = true;

      environment.systemPackages = with pkgs; [
        polonium
        kdePackages.kdeplasma-addons
      ];

      system.nixos.tags = [ "kde" ];

      # XDG Portal configuration (Plasma 6 enables xdg-desktop-portal-kde)
      xdg.portal.enable = true;

      services.pipewire = {
        enable = true;
        alsa.enable = true;
        pulse.enable = true;
        jack.enable = true;
      };
    };

  homeConfig =
    { osConfig, ... }:
    let
      theme = osConfig.myConfig.theme;
    in
    {
      ghostty = {
        enable = true;
        theme = theme.ghosttyTheme or theme.name;
        windowDecoration = true;
      };

      obsidian = {
        enable = true;
        theme = theme.obsidianTheme or "Default";
      };

      brave = {
        enable = true;
        themeExtensionId = theme.chromeThemeExtensionId;
      };

      stylix.targets.vscode.enable = false;
    };
}
