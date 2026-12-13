{
  homeConfig =
    {
      config,
      pkgs,
      lib,
      inputs,
      osConfig,
      ...
    }:
    let
      cfg = config.waybar;
      theme = osConfig.myConfig.theme;
    in
    {
      options.waybar = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable waybar configuration.";
        };

        desktop = lib.mkOption {
          type = lib.types.str;
          default = "hyprland";
          description = "Desktop environment for waybar configuration.";
        };

        sessionTarget = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Systemd session target to bind the waybar service to. If null, no service is created.";
        };

        configSource = lib.mkOption {
          type = lib.types.str;
          default = "dotfiles";
          description = "Source for waybar configuration (dotfiles or custom).";
        };

        customConfigPath = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
          description = "Custom path for waybar configuration when not using dotfiles.";
        };
      };

      config = lib.mkIf cfg.enable (
        let
          waybarRepo = inputs.dotfiles;

          hyprlandLayoutScript = pkgs.writeShellScript "waybar-hyprland-layout" ''
            layout=$(${pkgs.hyprland}/bin/hyprctl activeworkspace -j 2>/dev/null | ${pkgs.jq}/bin/jq -r '.tiledLayout // empty')
            if [ -z "$layout" ]; then
              layout=$(${pkgs.hyprland}/bin/hyprctl getoption general:layout -j 2>/dev/null | ${pkgs.jq}/bin/jq -r '.str // empty')
            fi
            case "$layout" in
              dwindle) echo "Dwindle" ;;
              master) echo "Master" ;;
              scrolling) echo "Scrolling" ;;
              monocle) echo "Monocle" ;;
              "") ;;
              *) echo "$layout" ;;
            esac
          '';

          waybarConfig =
            if cfg.configSource == "dotfiles" then
              pkgs.runCommand "waybar-config" { buildInputs = [ pkgs.jq ]; } ''
                mkdir -p $out
                cd ${waybarRepo}

                cd configs/waybar

                bash build.sh ${cfg.desktop} ${theme.name} $out
                ${lib.optionalString (cfg.desktop == "hyprland") ''
                  jq --arg exec "${hyprlandLayoutScript}" '
                    ."modules-left" = (."modules-left" + ["custom/layout"])
                    | ."custom/layout" = {
                        "exec": $exec,
                        "interval": 5,
                        "signal": 8,
                        "tooltip": false
                      }
                  ' "$out/config.json" > "$out/config.json.tmp"
                  mv "$out/config.json.tmp" "$out/config.json"
                  chmod +w "$out/style.css"
                  cat >> "$out/style.css" <<'EOF'

                  #custom-layout {
                    padding: 0 8px 0 0;
                  }
                  EOF
                ''}
              ''
            else
              cfg.customConfigPath;
        in
        {
          programs.waybar = {
            enable = true;
          };

          home.file.".config/waybar" = lib.mkIf (waybarConfig != null) {
            source = waybarConfig;
            recursive = true;
          };

          systemd.user.services.waybar = lib.mkIf (cfg.sessionTarget != null) {
            Unit = {
              Description = "Highly customizable Wayland bar";
              Documentation = "https://github.com/Alexays/Waybar/wiki";
              PartOf = [ cfg.sessionTarget ];
              After = [ cfg.sessionTarget ];
            };
            Service = {
              Type = "simple";
              ExecStart = "${pkgs.waybar}/bin/waybar -c %h/.config/waybar/config.json -s %h/.config/waybar/style.css";
              Restart = "on-failure";
              RestartSec = 1;
              TimeoutStopSec = 10;
            };
            Install = {
              WantedBy = [ cfg.sessionTarget ];
            };
          };
        }
      );
    };
}
