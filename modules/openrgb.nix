{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.rgb;

  no-rgb = pkgs.writeShellApplication {
    name = "no-rgb";
    runtimeInputs = [
      pkgs.openrgb
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = ''
      prev=0
      for _ in {1..30}; do
        count=$(openrgb --client 127.0.0.1:6742 --list-devices 2>/dev/null | grep -cE '^[0-9]+:' || true)
        if [ "$count" -gt 0 ] && [ "$count" -eq "$prev" ]; then
          exec openrgb --client 127.0.0.1:6742 --mode static --color 000000
        fi
        prev="$count"
        sleep 1
      done
      exec openrgb --noautoconnect --mode static --color 000000
    '';
  };

  sleepTargets = [
    "suspend.target"
    "hibernate.target"
    "hybrid-sleep.target"
    "suspend-then-hibernate.target"
  ];
in
{
  options.rgb = {
    enable = lib.mkEnableOption "OpenRGB support";

    motherboard = lib.mkOption {
      type = lib.types.enum [
        "amd"
        "intel"
      ];
      default = "amd";
      description = "Motherboard type for OpenRGB (amd, intel)";
    };

    profile = lib.mkOption {
      type = lib.types.str;
      default = "default";
      description = "OpenRGB profile to use on startup";
    };

    ramSupport = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Relax ACPI resource checks so i2c-piix4 can claim the SMBus used by RGB RAM.";
    };

    turnOffOnBoot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Turn off all RGB lighting at boot.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.hardware.openrgb = {
      enable = true;
      motherboard = cfg.motherboard;
    };

    # BIOS claims the SMBus range in ACPI, which blocks i2c-piix4 without this
    boot.kernelParams = lib.mkIf cfg.ramSupport [ "acpi_enforce_resources=lax" ];

    environment.systemPackages = [ pkgs.openrgb-with-all-plugins ];

    systemd.services.openrgb = {
      serviceConfig.ExecStart = lib.mkForce "${pkgs.openrgb}/bin/openrgb --server --server-port 6742 --profile ${cfg.profile}";
    };

    systemd.services.no-rgb = lib.mkIf cfg.turnOffOnBoot {
      description = "Turn off all RGB lighting";
      after = [ "openrgb.service" ];
      wants = [ "openrgb.service" ];
      serviceConfig = {
        ExecStart = "${no-rgb}/bin/no-rgb";
        Type = "oneshot";
        StateDirectory = "OpenRGB";
        WorkingDirectory = "/var/lib/OpenRGB";
        Environment = "HOME=/var/lib/OpenRGB";
      };
      wantedBy = [ "multi-user.target" ];
    };

    # USB HID handles go stale across suspend; restart openrgb before re-applying no-rgb
    systemd.services.no-rgb-resume = lib.mkIf cfg.turnOffOnBoot {
      description = "Restart OpenRGB and turn off RGB after suspend";
      after = sleepTargets;
      wantedBy = sleepTargets;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "no-rgb-resume" ''
          ${pkgs.coreutils}/bin/sleep 2
          ${pkgs.systemd}/bin/systemctl restart openrgb.service
          exec ${no-rgb}/bin/no-rgb
        '';
        StateDirectory = "OpenRGB";
        WorkingDirectory = "/var/lib/OpenRGB";
        Environment = "HOME=/var/lib/OpenRGB";
      };
    };
  };
}
