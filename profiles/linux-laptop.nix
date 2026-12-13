{
  nixosConfig =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    lib.mkIf config.profiles.linux-laptop {
      # Inherit linux-desktop profile
      profiles.linux-desktop = true;

      # TLP power management
      tlpSettings = {
        enable = true;
        profile = "thinkpad";
        cpu.maxFreqOnBat = 2400000; # 2.4GHz max on battery
      };

      # Lid switch behavior
      services.logind.settings.Login.HandleLidSwitch = "suspend-then-hibernate";
      services.logind.settings.Login.HandleLidSwitchExternalPower = "lock";
      services.logind.settings.Login.HandleLidSwitchDocked = "ignore";

      # Hibernation settings
      systemd.sleep.settings.Sleep = {
        HibernateDelaySec = "30m";
        SuspendState = "mem";
      };

      # Power button behavior
      services.logind.settings.Login.HandlePowerKey = "hibernate";
      services.logind.settings.Login.HandlePowerKeyLongPress = "poweroff";

      # Power Management
      powerManagement = {
        enable = true;
        powertop.enable = true;
      };
      boot.kernelParams = [ "mem_sleep_default=deep" ];
      services.thermald.enable = true;

      # Laptop-specific packages
      environment.systemPackages = with pkgs; [
        brightnessctl
        powertop
      ];

      # Allow video group to control backlight
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="backlight", KERNEL=="intel_backlight", RUN+="${pkgs.coreutils}/bin/chgrp video /sys/class/backlight/%k/brightness"
        ACTION=="add", SUBSYSTEM=="backlight", KERNEL=="intel_backlight", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys/class/backlight/%k/brightness"
      '';
    };

  homeConfig =
    {
      osConfig,
      lib,
      pkgs,
      ...
    }:
    let
      monitors = osConfig.myConfig.monitors;
      primaryMonitor = builtins.head (builtins.filter (m: m.primary) monitors);
    in
    lib.mkIf osConfig.profiles.linux-laptop {
      services.kanshi = {
        enable = true;
        settings = [
          {
            profile = {
              name = "docked";
              outputs = [
                {
                  criteria = primaryMonitor.name;
                  position = "0,1440";
                  status = "enable";
                }
                {
                  criteria = "DP-2";
                  mode = "2560x1440@60";
                  position = "0,0";
                  status = "enable";
                }
              ];
            };
          }
        ];
      };
    };
}
