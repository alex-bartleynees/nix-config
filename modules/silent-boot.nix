{ config, lib, pkgs, ... }:
let
  cfg = config.silentBoot;
  monitors = config.myConfig.monitors or [ ];
  primaryMonitor = lib.findFirst (m: m.primary or false) null monitors;
  defaultDeviceScale =
    if primaryMonitor != null && (primaryMonitor.scale or 1.0) > 1.0 then
      builtins.ceil primaryMonitor.scale
    else
      null;
in {
  options.silentBoot = {
    enable = lib.mkEnableOption "Enable silent boot";
    deviceScale = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = defaultDeviceScale;
      description =
        "Integer HiDPI scale factor for Plymouth (DeviceScale in plymouthd.conf). Defaults to ceiling of the primary monitor's scale when > 1.";
    };
  };
  config = lib.mkIf cfg.enable {
    boot = {
      consoleLogLevel = 3;
      kernelParams = [
        "quiet"
        "splash"
        "intremap=on"
        "boot.shell_on_fail"
        "udev.log_priority=3"
        "rd.systemd.show_status=auto"
      ];

      plymouth.enable = true;
      plymouth.extraConfig = ''
        DeviceTimeout=2
      '' + lib.optionalString (cfg.deviceScale != null) ''
        DeviceScale=${toString cfg.deviceScale}
      '';
      plymouth.font =
        "${pkgs.nerd-fonts.jetbrains-mono}/share/fonts/truetype/NerdFonts/JetBrainsMono/JetBrainsMonoNerdFont-Regular.ttf";
      plymouth.logo =
        "${pkgs.nixos-icons}/share/icons/hicolor/128x128/apps/nix-snowflake.png";
    };

    # Suppress uwsm startup chatter on TTY1 (still logged to journald)
    environment.sessionVariables.UWSM_SILENT_START = "1";
  };
}
