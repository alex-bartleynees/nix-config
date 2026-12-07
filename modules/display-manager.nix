{ config, lib, pkgs, users, ... }:
let cfg = config.displayManager;
in {
  options.displayManager = {
    # Enable display manager setup
    enable = lib.mkEnableOption "display manager setup";
    autoLogin = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Automatically log in to the display manager";
      };
      user = lib.mkOption {
        type = lib.types.str;
        default = (builtins.head users).username;
        description = "The user to log in automatically";
      };
      command = lib.mkOption {
        type = lib.types.str;
        default = "${pkgs.hyprland}/bin/start-hyprland";
        description = "The command to run for the initial session";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      services.greetd = { enable = true; };
      security.pam.services.greetd.enable = true;
      security.pam.services.greetd.enableGnomeKeyring = true;
      services.accounts-daemon.enable = true;
      services.displayManager.regreet = {
        enable = true;
        cageArgs = [ "-s" "-d" "-m" "last" ];
      };
      # Skip Type=idle's 5s wait for unrelated boot jobs (only needed for TTY text greeters)
      systemd.services.greetd.serviceConfig.Type = lib.mkForce "simple";
    })

    (lib.mkIf (cfg.autoLogin.enable && (builtins.length users == 1)) {
      services.greetd.settings = {
        initial_session = {
          command = cfg.autoLogin.command;
          user = cfg.autoLogin.user;
        };
      };

      systemd.services.greetd.serviceConfig = {
        Restart = lib.mkForce "always";
        RestartSec = "2s";
      };
    })
  ];

}
