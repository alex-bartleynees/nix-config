{
  config,
  lib,
  pkgs,
  users,
  ...
}:
let
  cfg = config.displayManager;
  monitors = config.myConfig.monitors or [ ];
  primaryMonitors = builtins.filter (m: m.primary or false) monitors;
  primaryMonitor = if primaryMonitors != [ ] then (builtins.head primaryMonitors).name else "";
  virtualDisplay =
    let
      vd = config.gaming.streaming.virtualDisplay or null;
    in
    if vd != null then vd else "";

  regreetWrapper =
    (pkgs.writeShellScriptBin "regreet" ''
      primary=${lib.escapeShellArg primaryMonitor}
      virtual=${lib.escapeShellArg virtualDisplay}

      if outputs=$(${pkgs.wlr-randr}/bin/wlr-randr --json 2>/dev/null); then
        mapfile -t all_outputs < <(printf '%s' "$outputs" | ${pkgs.jq}/bin/jq -r '.[].name')

        if [ "''${#all_outputs[@]}" -gt 1 ]; then
          target=""
          if [ -n "$primary" ]; then
            for o in "''${all_outputs[@]}"; do
              if [ "$o" = "$primary" ]; then
                target="$o"
                break
              fi
            done
          fi
          if [ -z "$target" ]; then
            for o in "''${all_outputs[@]}"; do
              if [ "$o" != "$virtual" ]; then
                target="$o"
                break
              fi
            done
          fi
          if [ -n "$target" ]; then
            args=(--output "$target" --on --pos 0,0)
            for o in "''${all_outputs[@]}"; do
              if [ "$o" != "$target" ]; then
                args+=(--output "$o" --off)
              fi
            done
            ${pkgs.wlr-randr}/bin/wlr-randr "''${args[@]}" || true
          fi
        fi
      fi

      exec ${pkgs.regreet}/bin/regreet "$@"
    '').overrideAttrs
      { inherit (pkgs.regreet) version; };

  # Log cage/wlroots errors to journald (`journalctl -t cage`) and disable atomic KMS only for the greeter
  regreetSession = pkgs.writeShellScript "regreet-session" ''
    exec ${pkgs.systemd}/bin/systemd-cat -t cage -- \
      ${pkgs.coreutils}/bin/env WLR_DRM_NO_ATOMIC=1 \
      ${pkgs.dbus}/bin/dbus-run-session \
      ${lib.getExe pkgs.cage} ${lib.escapeShellArgs config.services.displayManager.regreet.cageArgs} -- \
      ${lib.getExe regreetWrapper}
  '';
in
{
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
      services.greetd = {
        enable = true;
        settings.default_session.command = "${regreetSession}";
      };
      security.pam.services.greetd.enable = true;
      security.pam.services.greetd.enableGnomeKeyring = true;
      services.accounts-daemon.enable = true;
      services.displayManager.regreet = {
        enable = true;
        package = regreetWrapper;
        # Avoid `cage -m last`: it selects forced-connected virtual outputs (e.g. DP-3)
        # over the real display and segfaults on exit in cage 0.3.1 with multiple outputs.
        # regreetWrapper enables only the primary (or first non-virtual) output via wlr-randr.
        cageArgs = [
          "-s"
          "-d"
        ];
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
