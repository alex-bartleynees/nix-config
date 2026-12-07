{ config, lib, pkgs, ... }:
let
  cfg = config.rgb;

  no-rgb = pkgs.writeScriptBin "no-rgb" ''
    #!/bin/sh
    for _ in $(seq 1 30); do
      if ${pkgs.openrgb}/bin/openrgb --client 127.0.0.1:6742 --list-devices >/dev/null 2>&1; then
        exec ${pkgs.openrgb}/bin/openrgb --client 127.0.0.1:6742 --mode static --color 000000
      fi
      sleep 1
    done
    exec ${pkgs.openrgb}/bin/openrgb --noautoconnect --mode static --color 000000
  '';
in {
  options.rgb = {
    enable = lib.mkEnableOption "OpenRGB support";

    motherboard = lib.mkOption {
      type = lib.types.enum [ "amd" "intel" ];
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
      serviceConfig.ExecStart = lib.mkForce
        "${pkgs.openrgb}/bin/openrgb --server --server-port 6742 --profile ${cfg.profile}";
    };

    systemd.services.no-rgb = lib.mkIf cfg.turnOffOnBoot {
      description = "Turn off all RGB lighting";
      after = [ "openrgb.service" ];
      serviceConfig = {
        ExecStart = "${no-rgb}/bin/no-rgb";
        Type = "simple";
        StateDirectory = "OpenRGB";
        WorkingDirectory = "/var/lib/OpenRGB";
        Environment = "HOME=/var/lib/OpenRGB";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
