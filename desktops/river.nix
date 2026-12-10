{
  nixosConfig = { pkgs, ... }: {
    imports = [ ./common/wayland.nix ./common/wlroots.nix ];
    environment.systemPackages = with pkgs; [ river-classic ];

    programs.river-classic = { enable = true; };

    programs.uwsm = {
      enable = true;
      waylandCompositors.river = {
        binPath = "/run/current-system/sw/bin/river";
        prettyName = "River";
        comment = "River compositor with UWSM";
      };
    };

    qt = { enable = true; };

    programs.xwayland.enable = true;

    environment.sessionVariables = {
      XDG_CURRENT_DESKTOP = "river";
      XDG_SESSION_DESKTOP = "river";
    };

    xdg.portal = {
      enable = true;
      wlr.enable = true;
      extraPortals =
        [ pkgs.xdg-desktop-portal-gtk pkgs.xdg-desktop-portal-wlr ];
      config.common.default = [ "wlr" ];
      xdgOpenUsePortal = true;
    };

    displayManager = {
      enable = true;
      autoLogin = {
        enable = true;
        command =
          "${pkgs.coreutils}/bin/env UWSM_SILENT_START=1 ${pkgs.uwsm}/bin/uwsm start -g -1 -- ${pkgs.river-classic}/bin/river";
      };
    };

    system.nixos.tags = [ "river" ];
  };

  homeConfig = { pkgs, config, lib, osConfig, ... }:
    let
      theme = osConfig.myConfig.theme;
      monitors = osConfig.myConfig.monitors;
      colors = theme.themeColors;
      background = theme.wallpaper;
    in {
      imports = [ ./common/linux-desktop.nix ];

      # Enable hypridle with theme wallpaper
      hypridle = {
        enable = true;
        wallpaper = background;
        displayOffCommand = "${pkgs.wlopm}/bin/wlopm --off '*'";
        displayOnCommand = "${pkgs.wlopm}/bin/wlopm --on '*'";
      };

      home.packages = with pkgs; [ river-classic river-bsp-layout wlr-randr ];

      waybar.sessionTarget = "river-session.target";

      udiskie = {
        enable = true;
        sessionTarget = "river-session.target";
      };

      awww = {
        enable = true;
        sessionTarget = "river-session.target";
        wallpaper = background;
      };

      wayland.windowManager.river = {
        enable = true;
        package = pkgs.river-classic;
        xwayland.enable = true;

        settings = {
          # Set keyboard layout
          keyboard-layout = "us";

          # Set repeat rate and delay
          set-repeat = "50 300";

          # Set border colors
          border-color-focused =
            lib.mkForce "0x${builtins.substring 1 6 colors.active_border}";
          border-color-unfocused =
            lib.mkForce "0x${builtins.substring 1 6 colors.inactive_border}";
          border-color-urgent =
            lib.mkForce "0x${builtins.substring 1 6 colors.locked_active}";
          border-width = 2;

          # Set the default layout generator
          default-layout = "bsp-layout";

          # Key mappings - using Alt as modifier (consistent with Sway/Hyprland)
          map = {
            normal = {
              # Application shortcuts
              "Alt T" = "spawn ghostty";
              "Alt B" = "spawn brave";
              "Alt C" = "spawn code";
              "Alt D" =
                "spawn 'rofi -show drun -theme $HOME/.config/rofi/themes/colors/${theme.name}.rasi'";
              "Alt+Shift P" =
                "spawn '$HOME/.local/bin/powermenu powermenu-${theme.name}'";
              "Alt+Shift T" =
                "spawn '$HOME/.local/bin/themeselector powermenu-${theme.name}'";
              "Alt+Shift W" =
                "spawn '$HOME/.local/bin/wallpaper ${theme.name}'";
              "Alt I" = "spawn '$HOME/.local/bin/keybindings ${theme.name}'";

              # Screenshot
              "Alt P" =
                "spawn 'sh -c \"grim -g \\\"$(slurp -d)\\\" - | wl-copy\"'";

              # Lock screen
              "Control+Alt L" = "spawn 'hyprlock'";

              # Window management
              "Alt Q" = "close";
              "Alt+Shift E" = "exit";

              # Focus movement (Vi keys)
              "Alt J" = "focus-view next";
              "Alt K" = "focus-view previous";
              "Alt H" = "send-layout-cmd rivertile 'main-ratio -0.05'";
              "Alt L" = "send-layout-cmd rivertile 'main-ratio +0.05'";

              # Move windows
              "Alt+Shift J" = "swap next";
              "Alt+Shift K" = "swap previous";
              "Alt+Shift H" = "send-layout-cmd rivertile 'main-count +1'";
              "Alt+Shift L" = "send-layout-cmd rivertile 'main-count -1'";

              # Focus outputs
              "Alt Period" = "focus-output next";
              "Alt Comma" = "focus-output previous";
              "Alt+Shift Period" = "send-to-output next";
              "Alt+Shift Comma" = "send-to-output previous";

              # Zoom focused view to top
              "Alt Return" = "zoom";

              # Toggle states
              "Alt Space" = "toggle-float";
              "Alt F" = "toggle-fullscreen";

              # Layout orientation
              "Alt Up" = "send-layout-cmd rivertile 'main-location top'";
              "Alt Right" = "send-layout-cmd rivertile 'main-location right'";
              "Alt Down" = "send-layout-cmd rivertile 'main-location bottom'";
              "Alt Left" = "send-layout-cmd rivertile 'main-location left'";

              # Passthrough mode
              "Alt F11" = "enter-mode passthrough";

              # Workspaces (tags in River)
              "Alt 1" = "set-focused-tags 1";
              "Alt 2" = "set-focused-tags 2";
              "Alt 3" = "set-focused-tags 4";
              "Alt 4" = "set-focused-tags 8";
              "Alt 5" = "set-focused-tags 16";
              "Alt 6" = "set-focused-tags 32";
              "Alt 7" = "set-focused-tags 64";
              "Alt 8" = "set-focused-tags 128";
              "Alt 9" = "set-focused-tags 256";
              "Alt 0" = "set-focused-tags 4294967295";

              # Move to workspaces
              "Alt+Shift 1" = "set-view-tags 1";
              "Alt+Shift 2" = "set-view-tags 2";
              "Alt+Shift 3" = "set-view-tags 4";
              "Alt+Shift 4" = "set-view-tags 8";
              "Alt+Shift 5" = "set-view-tags 16";
              "Alt+Shift 6" = "set-view-tags 32";
              "Alt+Shift 7" = "set-view-tags 64";
              "Alt+Shift 8" = "set-view-tags 128";
              "Alt+Shift 9" = "set-view-tags 256";
              "Alt+Shift 0" = "set-view-tags 4294967295";

              # Toggle focus of tags
              "Alt+Control 1" = "toggle-focused-tags 1";
              "Alt+Control 2" = "toggle-focused-tags 2";
              "Alt+Control 3" = "toggle-focused-tags 4";
              "Alt+Control 4" = "toggle-focused-tags 8";
              "Alt+Control 5" = "toggle-focused-tags 16";
              "Alt+Control 6" = "toggle-focused-tags 32";
              "Alt+Control 7" = "toggle-focused-tags 64";
              "Alt+Control 8" = "toggle-focused-tags 128";
              "Alt+Control 9" = "toggle-focused-tags 256";

              # Toggle view tags
              "Alt+Shift+Control 1" = "toggle-view-tags 1";
              "Alt+Shift+Control 2" = "toggle-view-tags 2";
              "Alt+Shift+Control 3" = "toggle-view-tags 4";
              "Alt+Shift+Control 4" = "toggle-view-tags 8";
              "Alt+Shift+Control 5" = "toggle-view-tags 16";
              "Alt+Shift+Control 6" = "toggle-view-tags 32";
              "Alt+Shift+Control 7" = "toggle-view-tags 64";
              "Alt+Shift+Control 8" = "toggle-view-tags 128";
              "Alt+Shift+Control 9" = "toggle-view-tags 256";

              # Scratchpad
              "Alt+Control+Shift minus" = "set-view-tags 1048576";
              "Alt+Control minus" = "toggle-focused-tags 1048576";

              # Media keys in normal mode
              "None XF86AudioRaiseVolume" =
                "spawn 'pactl set-sink-volume @DEFAULT_SINK@ +10%'";
              "None XF86AudioLowerVolume" =
                "spawn 'pactl set-sink-volume @DEFAULT_SINK@ -10%'";
              "None XF86AudioMute" =
                "spawn 'pactl set-sink-mute @DEFAULT_SINK@ toggle'";
              "None XF86AudioMicMute" =
                "spawn 'pactl set-source-mute @DEFAULT_SOURCE@ toggle'";
              "None XF86MonBrightnessUp" = "spawn 'brightnessctl set +5%'";
              "None XF86MonBrightnessDown" = "spawn 'brightnessctl set 5%-'";
            };

            # Media keys for both normal and locked modes
            locked = {
              "None XF86AudioRaiseVolume" =
                "spawn 'pactl set-sink-volume @DEFAULT_SINK@ +10%'";
              "None XF86AudioLowerVolume" =
                "spawn 'pactl set-sink-volume @DEFAULT_SINK@ -10%'";
              "None XF86AudioMute" =
                "spawn 'pactl set-sink-mute @DEFAULT_SINK@ toggle'";
              "None XF86AudioMicMute" =
                "spawn 'pactl set-source-mute @DEFAULT_SOURCE@ toggle'";
              "None XF86MonBrightnessUp" = "spawn 'brightnessctl set +5%'";
              "None XF86MonBrightnessDown" = "spawn 'brightnessctl set 5%-'";
            };

            # Passthrough mode
            passthrough = { "Alt F11" = "enter-mode normal"; };
          };

          # Mouse bindings
          map-pointer = {
            normal = {
              "Alt BTN_LEFT" = "move-view";
              "Alt BTN_RIGHT" = "resize-view";
              "Alt BTN_MIDDLE" = "toggle-float";
            };
          };
        };

        extraConfig = ''
          # Scratchpad configuration
          # Set spawn tagmask to ensure new windows do not have the scratchpad tag unless explicitly set
          riverctl spawn-tagmask $((((1 << 32) - 1) ^ (1 << 20)))

          # Output configuration
          ${pkgs.wlr-randr}/bin/wlr-randr ${
            lib.concatMapStringsSep " " (m:
              "--output ${m.name} --scale ${toString m.scale} --pos ${
                toString m.x
              },${toString m.y}" + lib.optionalString (m.transform != 0)
              " --transform ${toString (360 - m.transform)}") monitors
          }

          # Server Side Decorations (SSD) rules for border visibility
          riverctl rule-add -app-id "brave-browser" ssd
          riverctl rule-add -app-id "code" ssd
          riverctl rule-add -app-id "firefox" ssd
          riverctl rule-add -app-id "thunar" ssd
          riverctl rule-add -app-id "discord" ssd
          riverctl rule-add -app-id "steam" ssd
          riverctl rule-add -app-id "chromium-browser" ssd
          riverctl rule-add -app-id "com.mitchellh.ghostty" ssd

          # Bitwarden browser extension popups
          riverctl rule-add -app-id "*nngceckbapebfimnlniiiahkandclblb*" float
          riverctl rule-add -title "Bitwarden" float
          riverctl rule-add -title "_crx_nngceckbapebfimnlniiiahkandclblb" float
          riverctl rule-add -title "Extension: (Bitwarden*" float

          # Startup applications
          dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP &
          systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP &
          nm-applet &
          blueman-applet &

          # UWSM finalize for proper session management
          uwsm finalize SWAYSOCK I3SOCK XCURSOR_SIZE XCURSOR_THEME &

          # Start rivertile layout generator
          #rivertile -view-padding 6 -outer-padding 6 &
          river-bsp-layout --inner-gap 5 --outer-gap 10 --split-perc 0.5 &

          # Ensure borders are visible by setting focus ring
          riverctl focus-follows-cursor normal
        '';

        extraSessionVariables = {
          XCURSOR_SIZE = "24";
          NIXOS_OZONE_WL = "1";
          XDG_SESSION_TYPE = "wayland";
          XDG_CURRENT_DESKTOP = "river";
          XDG_SESSION_DESKTOP = "river";
        };
      };

      # XDG configuration for River/UWSM compatibility
      xdg.configFile."uwsm/env".source =
        "${config.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh";

    };
}
