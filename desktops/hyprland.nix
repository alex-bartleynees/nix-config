{
  nixosConfig =
    { pkgs, ... }:
    {
      imports = [ ./common/wayland.nix ];
      programs.hyprland = {
        enable = true;
        withUWSM = false;
        xwayland.enable = true;
      };

      xdg.portal = {
        enable = true;
        wlr.enable = true;
        extraPortals = with pkgs; [
          xdg-desktop-portal-hyprland
          xdg-desktop-portal-gtk
        ];
      };

      environment.sessionVariables = {
        XDG_CURRENT_DESKTOP = "Hyprland";
        XDG_SESSION_DESKTOP = "Hyprland";
      };

      environment.systemPackages = with pkgs; [ hyprutils ];

      displayManager = {
        enable = true;
        autoLogin = {
          enable = true;
        };
      };

      system.nixos.tags = [ "hyprland" ];
    };

  homeConfig =
    {
      pkgs,
      config,
      lib,
      osConfig,
      ...
    }:
    let
      theme = osConfig.myConfig.theme;
      monitors = osConfig.myConfig.monitors;
      colors = theme.themeColors;
      background = theme.wallpaper;

      hexToRgb = hex: "rgb(${builtins.substring 1 6 hex})";

      primaryMonitors = builtins.filter (m: m.primary) monitors;
      primaryMonitor = if primaryMonitors != [ ] then builtins.head primaryMonitors else null;
      secondaryMonitors = builtins.filter (m: !m.primary) monitors;
      hasSecondary = secondaryMonitors != [ ];
      secondaryMonitor = if hasSecondary then builtins.head secondaryMonitors else primaryMonitor;

      toRef = m: if m.description != "" then "desc:${m.description}" else m.name;

      toMonitorSpec =
        m:
        {
          output = toRef m;
          mode = "${toString m.width}x${toString m.height}@${toString m.refresh}";
          position = "${toString m.x}x${toString m.y}";
          scale = m.scale;
        }
        // lib.optionalAttrs m.vrr { vrr = 2; }
        // lib.optionalAttrs (m.transform != 0) {
          transform = (360 - m.transform) / 90;
        }
        // lib.optionalAttrs m.hdr {
          bitdepth = 10;
          cm = "auto";
          sdr_min_luminance = 5.0e-3;
          sdr_max_luminance = 200;
          sdrbrightness = m.sdrBrightness;
          sdrsaturation = m.sdrSaturation;
        };

      virtualDisplay = osConfig.gaming.streaming.virtualDisplay or null;

      generatedMonitors =
        (
          if monitors != [ ] then
            map toMonitorSpec monitors
          else
            [
              {
                output = "";
                mode = "preferred";
                position = "auto";
                scale = 1;
              }
            ]
        )
        ++ lib.optional (virtualDisplay != null) {
          output = virtualDisplay;
          disabled = true;
        };

      generatedWorkspaces =
        (
          if monitors == [ ] || primaryMonitor == null then
            [ ]
          else
            let
              primaryRef = toRef primaryMonitor;
              secondaryRef = if hasSecondary then toRef secondaryMonitor else primaryRef;
              primaryWS = builtins.genList (
                i:
                let
                  ws = i + 1;
                in
                {
                  workspace = toString ws;
                  monitor = primaryRef;
                }
                // lib.optionalAttrs (ws == 1) { default = true; }
              ) 5;
              secondaryWS = builtins.genList (
                i:
                let
                  ws = i + 6;
                in
                {
                  workspace = toString ws;
                  monitor = secondaryRef;
                  layout_opts = {
                    direction = "down";
                  };
                }
                // lib.optionalAttrs (ws == 6) { default = true; }
              ) 5;
            in
            if hasSecondary then
              primaryWS ++ secondaryWS
            else
              builtins.genList (
                i:
                let
                  ws = i + 1;
                in
                {
                  workspace = toString ws;
                  monitor = primaryRef;
                }
                // lib.optionalAttrs (ws == 1) { default = true; }
              ) 10
        )
        ++ lib.optional (virtualDisplay != null) {
          workspace = "name:gaming";
          monitor = virtualDisplay;
          default = true;
        };

      lua = lib.generators.mkLuaInline;
      mod = "ALT";
      terminal = "ghostty";
      browser = "brave";
      lock = "hyprlock";

      mkBind = keys: action: {
        _args = [
          keys
          (lua action)
        ];
      };
      mkBindOpts = keys: action: opts: {
        _args = [
          keys
          (lua action)
          opts
        ];
      };
      mkExec = cmd: "hl.dsp.exec_cmd(${lib.generators.toLua { } cmd})";
      mkLayoutBind =
        keys: layout:
        mkBind keys ''
          function()
            hl.config({ general = { layout = "${layout}" } })
            hl.exec_cmd("${pkgs.procps}/bin/pkill -RTMIN+8 waybar")
          end'';

      workspaceBinds = lib.concatMap (
        i:
        let
          key = toString (if i == 10 then 0 else i);
        in
        [
          (mkBind "${mod} + ${key}" "hl.dsp.focus({ workspace = ${toString i} })")
          (mkBind "${mod} + SHIFT + ${key}" "hl.dsp.window.move({ workspace = ${toString i} })")
        ]
      ) (lib.range 1 10);
    in
    {
      imports = [ ./common/linux-desktop.nix ];

      hypridle = {
        enable = true;
        wallpaper = background;
        displayOffCommand = "${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.dpms({ action = \"off\" })'";
        displayOnCommand = "${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'";
      };

      waybar.sessionTarget = "hyprland-session.target";

      udiskie = {
        enable = true;
        sessionTarget = "hyprland-session.target";
      };

      awww = {
        enable = true;
        sessionTarget = "hyprland-session.target";
        wallpaper = background;
      };

      home.packages = with pkgs; [ hyprpaper ];

      stylix.targets.hyprland.enable = false;

      wayland.windowManager.hyprland = {
        enable = true;
        configType = "lua";
        package = null;
        portalPackage = null;
        systemd.enable = true;
        systemd.variables = [ "--all" ];

        settings = {
          monitor = generatedMonitors;
          workspace_rule = generatedWorkspaces;

          # Environment variables
          env = [
            {
              _args = [
                "XCURSOR_SIZE"
                "24"
              ];
            }
            {
              _args = [
                "HYPRCURSOR_SIZE"
                "24"
              ];
            }
          ];

          # Core compositor configuration
          config = {
            general = {
              gaps_in = 10;
              gaps_out = 10;
              border_size = 3;
              col = {
                active_border = hexToRgb colors.active_border;
                inactive_border = hexToRgb colors.inactive_border;
              };
              resize_on_border = false;
              allow_tearing = true;
              layout = "dwindle";
            };

            decoration = {
              rounding = 5;
              active_opacity = 1.0;
              inactive_opacity = 1.0;
              blur = {
                enabled = true;
                passes = 2;
                size = 3;
                noise = 2.0e-2;
                brightness = 0.9;
                contrast = 0.9;
                vibrancy = 0.1;
              };
            };

            animations = {
              enabled = true;
            };

            dwindle = {
              preserve_split = true;
            };

            scrolling = {
              fullscreen_on_one_column = true;
              column_width = 1;
              focus_fit_method = 0;
              follow_focus = true;
              follow_min_visible = 0.4;
              explicit_column_widths = "0.333, 0.5, 0.667, 1.0";
              direction = "right";
            };

            group = {
              col = {
                border_active = hexToRgb colors.active_border;
                border_inactive = hexToRgb colors.inactive_border;
                border_locked_active = hexToRgb colors.locked_active;
                border_locked_inactive = hexToRgb colors.locked_inactive;
              };

              groupbar = {
                enabled = true;
                font_family = "JetBrainsMono Nerd Font";
                font_size = 12;
                gradients = false;
                height = 16;
                priority = 3;
                render_titles = true;
                scrolling = true;
                text_color = hexToRgb colors.text;
                col = {
                  active = hexToRgb colors.groupbar_active;
                  inactive = hexToRgb colors.groupbar_inactive;
                  locked_active = hexToRgb colors.groupbar_locked_active;
                  locked_inactive = hexToRgb colors.groupbar_locked_inactive;
                };
              };
            };

            input = {
              kb_layout = "us";
              follow_mouse = 1;
              touchpad = {
                natural_scroll = true;
              };
              sensitivity = 0;
            };

            misc = {
              force_default_wallpaper = 0;
              disable_hyprland_logo = true;
              enable_swallow = true;
              swallow_regex = "^(ghostty|kitty|alacritty)$";
              vrr = 2;
            };

            xwayland = {
              force_zero_scaling = true;
            };
          };

          # Animation curves (ported from MangoWC)
          curve = [
            {
              _args = [
                "mangoSmooth"
                {
                  type = "bezier";
                  points = [
                    [
                      0.46
                      1.0
                    ]
                    [
                      0.29
                      1.0
                    ]
                  ];
                }
              ];
            }
            {
              _args = [
                "mangoClose"
                {
                  type = "bezier";
                  points = [
                    [
                      8.0e-2
                      0.92
                    ]
                    [
                      0.0
                      1.0
                    ]
                  ];
                }
              ];
            }
            {
              _args = [
                "linear"
                {
                  type = "bezier";
                  points = [
                    [
                      0.0
                      0.0
                    ]
                    [
                      1.0
                      1.0
                    ]
                  ];
                }
              ];
            }
          ];

          # Animations (ported from MangoWC)
          animation = [
            {
              leaf = "windowsIn";
              enabled = true;
              speed = 1.5;
              bezier = "mangoSmooth";
              style = "popin 30%";
            }
            {
              leaf = "windowsOut";
              enabled = true;
              speed = 2.5;
              bezier = "mangoClose";
              style = "slide";
            }
            {
              leaf = "windowsMove";
              enabled = true;
              speed = 2.0;
              bezier = "mangoSmooth";
            }
            {
              leaf = "fadeIn";
              enabled = true;
              speed = 1.5;
              bezier = "mangoSmooth";
            }
            {
              leaf = "fadeOut";
              enabled = true;
              speed = 2.5;
              bezier = "linear";
            }
            {
              leaf = "layersIn";
              enabled = true;
              speed = 1.5;
              bezier = "mangoSmooth";
              style = "fade";
            }
            {
              leaf = "layersOut";
              enabled = true;
              speed = 2.0;
              bezier = "mangoClose";
              style = "fade";
            }
            {
              leaf = "border";
              enabled = true;
              speed = 2.0;
              bezier = "mangoSmooth";
            }
            {
              leaf = "borderangle";
              enabled = true;
              speed = 2.0;
              bezier = "mangoSmooth";
            }
            {
              leaf = "workspaces";
              enabled = true;
              speed = 1.5;
              bezier = "mangoSmooth";
              style = "slide";
            }
          ];

          # Touchpad gestures
          gesture = [
            {
              fingers = 3;
              direction = "horizontal";
              action = "workspace";
            }
            {
              fingers = 3;
              direction = "up";
              action = "fullscreen";
            }
            {
              fingers = 3;
              direction = "down";
              action = "close";
            }
            {
              fingers = 4;
              direction = "horizontal";
              action = "workspace";
            }
          ];

          # Lifecycle hooks (autostart)
          on = [
            {
              _args = [
                "hyprland.start"
                (lua ''
                  function()
                    hl.exec_cmd("nm-applet")
                    hl.exec_cmd("blueman-applet")
                  end'')
              ];
            }
          ];

          # Key bindings
          bind = [
            # Window management
            (mkBind "${mod} + Q" "hl.dsp.window.close()")
            (mkBind "${mod} + T" (mkExec terminal))
            (mkBind "${mod} + B" (mkExec browser))
            (mkBind "${mod} + C" (mkExec "code"))
            (mkBind "${mod} + D" (
              mkExec "rofi -show drun -theme $HOME/.config/rofi/themes/colors/${theme.name}.rasi"
            ))
            (mkBind "${mod} + SHIFT + P" (mkExec "$HOME/.local/bin/powermenu powermenu-${theme.name}"))
            (mkBind "${mod} + SHIFT + T" (mkExec "$HOME/.local/bin/themeselector powermenu-${theme.name}"))
            (mkBind "${mod} + SHIFT + W" (mkExec "$HOME/.local/bin/wallpaper ${theme.name}"))
            (mkBind "${mod} + I" (mkExec "$HOME/.local/bin/keybindings ${theme.name}"))
            (mkBind "${mod} + space" (mkExec "vicinae toggle"))
            (mkBind "${mod} + F" "hl.dsp.window.fullscreen()")
            (mkBind "${mod} + SHIFT + space" ''hl.dsp.window.float({ action = "toggle" })'')
            (mkBind "${mod} + P" (mkExec ''grim -g "$(slurp -d)" - | wl-copy''))

            # Focus movement (Vi keys)
            (mkBind "${mod} + H" ''hl.dsp.focus({ direction = "left" })'')
            (mkBind "${mod} + L" ''hl.dsp.focus({ direction = "right" })'')
            (mkBind "${mod} + K" ''hl.dsp.focus({ direction = "up" })'')
            (mkBind "${mod} + J" ''hl.dsp.focus({ direction = "down" })'')

            # Focus movement (Arrow keys)
            (mkBind "${mod} + left" ''hl.dsp.focus({ direction = "left" })'')
            (mkBind "${mod} + right" ''hl.dsp.focus({ direction = "right" })'')
            (mkBind "${mod} + up" ''hl.dsp.focus({ direction = "up" })'')
            (mkBind "${mod} + down" ''hl.dsp.focus({ direction = "down" })'')

            # Move windows (Vi keys)
            (mkBind "${mod} + SHIFT + H" ''hl.dsp.window.move({ direction = "left" })'')
            (mkBind "${mod} + SHIFT + L" ''hl.dsp.window.move({ direction = "right" })'')
            (mkBind "${mod} + SHIFT + K" ''hl.dsp.window.move({ direction = "up" })'')
            (mkBind "${mod} + SHIFT + J" ''hl.dsp.window.move({ direction = "down" })'')

            # Move windows (Arrow keys)
            (mkBind "${mod} + SHIFT + left" ''hl.dsp.window.move({ direction = "left" })'')
            (mkBind "${mod} + SHIFT + right" ''hl.dsp.window.move({ direction = "right" })'')
            (mkBind "${mod} + SHIFT + up" ''hl.dsp.window.move({ direction = "up" })'')
            (mkBind "${mod} + SHIFT + down" ''hl.dsp.window.move({ direction = "down" })'')
          ]
          ++ workspaceBinds
          ++ [
            # Layout switching
            (mkBind "${mod} + R" ''
              function()
                local layouts = { "dwindle", "master", "scrolling", "monocle" }
                local cur = hl.get_config("general.layout")
                local next_layout = layouts[1]
                for i, l in ipairs(layouts) do
                  if l == cur then
                    next_layout = layouts[(i % #layouts) + 1]
                    break
                  end
                end
                hl.config({ general = { layout = next_layout } })
                hl.exec_cmd("${pkgs.procps}/bin/pkill -RTMIN+8 waybar")
              end'')
            (mkLayoutBind "${mod} + S" "master")
            (mkBind "${mod} + W" "hl.dsp.group.toggle()")
            (mkLayoutBind "${mod} + E" "dwindle")
            (mkLayoutBind "${mod} + A" "scrolling")
            (mkLayoutBind "${mod} + M" "monocle")

            # Scrolling layout controls
            (mkBind "${mod} + period" ''hl.dsp.layout("move +col")'')
            (mkBind "${mod} + comma" ''hl.dsp.layout("move -col")'')
            (mkBind "${mod} + SHIFT + period" ''hl.dsp.layout("swapcol r")'')
            (mkBind "${mod} + SHIFT + comma" ''hl.dsp.layout("swapcol l")'')
            (mkBind "${mod} + equal" ''hl.dsp.layout("colresize +0.1")'')
            (mkBind "${mod} + minus" ''hl.dsp.layout("colresize -0.1")'')
            (mkBind "${mod} + SHIFT + equal" ''hl.dsp.layout("colresize +conf")'')
            (mkBind "${mod} + SHIFT + minus" ''hl.dsp.layout("colresize -conf")'')
            (mkBind "${mod} + Y" ''hl.dsp.layout("fit active")'')
            (mkBind "${mod} + SHIFT + Y" ''hl.dsp.layout("togglefit")'')
            (mkBind "${mod} + O" ''hl.dsp.layout("promote")'')

            # Monocle layout controls
            (mkBind "${mod} + N" ''hl.dsp.layout("cyclenext")'')
            (mkBind "${mod} + SHIFT + N" ''hl.dsp.layout("cycleprev")'')

            # Togglegroup navigation
            (mkBind "${mod} + TAB" "hl.dsp.group.next()")
            (mkBind "${mod} + SHIFT + TAB" "hl.dsp.group.prev()")

            # Configuration
            (mkBind "${mod} + SHIFT + C" "hl.dsp.reload_config()")
            (mkBind "${mod} + SHIFT + E" "hl.dsp.exit()")

            # Scratchpad
            (mkBind "${mod} + CTRL + SHIFT + minus" ''hl.dsp.window.move({ workspace = "special" })'')
            (mkBind "${mod} + CTRL + minus" "hl.dsp.workspace.toggle_special()")

            # Lock and display control
            (mkBind "CTRL + ${mod} + L" (mkExec lock))
            (mkBind "${mod} + CTRL + W" ''hl.dsp.dpms({ action = "on" })'')
            (mkBind "${mod} + CTRL + M" ''
              function()
                hl.monitor({
                  output = "desc:LG Electronics 27GL850 006NTDVG0786",
                  disabled = true,
                })
              end'')
            (mkBind "${mod} + CTRL + SHIFT + M" ''
              function()
                hl.monitor({
                  output = "desc:LG Electronics 27GL850 006NTDVG0786",
                  mode = "2560x1440@100",
                  position = "2560x0",
                  scale = 1,
                  transform = 3,
                })
              end'')

            # Resize mode
            (mkBind "${mod} + SHIFT + R" ''hl.dsp.submap("resize")'')

            # Horizontal scroll to move focus (direction-aware for scrolling layout)
            (mkBind "mouse_right" ''hl.dsp.layout("move +col")'')
            (mkBind "mouse_left" ''hl.dsp.layout("move -col")'')

            # Function keys
            (mkBindOpts "XF86AudioRaiseVolume" (mkExec "wpctl set-volume @DEFAULT_AUDIO_SINK@ 10%+") {
              locked = true;
              repeating = true;
            })
            (mkBindOpts "XF86AudioLowerVolume" (mkExec "wpctl set-volume @DEFAULT_AUDIO_SINK@ 10%-") {
              locked = true;
              repeating = true;
            })
            (mkBindOpts "XF86MonBrightnessUp" (mkExec "brightnessctl set +5%") {
              locked = true;
              repeating = true;
            })
            (mkBindOpts "XF86MonBrightnessDown" (mkExec "brightnessctl set 5%-") {
              locked = true;
              repeating = true;
            })

            # Special keys
            (mkBindOpts "XF86AudioMute" (mkExec "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle") {
              locked = true;
            })
            (mkBindOpts "XF86AudioMicMute" (mkExec "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle") {
              locked = true;
            })

            # Mouse bindings
            (mkBindOpts "${mod} + mouse:272" "hl.dsp.window.drag()" {
              mouse = true;
            })
            (mkBindOpts "${mod} + mouse:273" "hl.dsp.window.resize()" {
              mouse = true;
            })
          ];

          window_rule = [
            {
              name = "steam-idle-inhibit";
              match.class = "^(steam)$";
              idle_inhibit = "focus";
            }
            {
              name = "steamwebhelper-idle-inhibit";
              match.class = "^(steamwebhelper)$";
              idle_inhibit = "focus";
            }
            {
              name = "steam-big-picture-idle-inhibit";
              match.title = "^(Steam Big Picture Mode)$";
              idle_inhibit = "focus";
              fullscreen = true;
              workspace = "name:gaming";
            }
            {
              name = "gamescope-idle-inhibit";
              match.class = "^(gamescope)$";
              idle_inhibit = "focus";
            }
            {
              name = "steam-app";
              match.class = "^(steam_app_.*)$";
              idle_inhibit = "focus";
              fullscreen = true;
              immediate = true;
            }
            {
              name = "bitwarden-extension-class";
              match.class = "^.*nngceckbapebfimnlniiiahkandclblb.*$";
              float = true;
              center = true;
              size = "400 600";
            }
            {
              name = "bitwarden-extension-title";
              match.title = "^(Bitwarden|_crx_nngceckbapebfimnlniiiahkandclblb|Extension: \\(Bitwarden.*)$";
              float = true;
              center = true;
              size = "400 600";
            }
          ];
        };

        submaps.resize.settings.bind = [
          (mkBindOpts "h" "hl.dsp.window.resize({ x = -20, y = 0, relative = true })" {
            repeating = true;
          })
          (mkBindOpts "l" "hl.dsp.window.resize({ x = 20, y = 0, relative = true })" {
            repeating = true;
          })
          (mkBindOpts "k" "hl.dsp.window.resize({ x = 0, y = -20, relative = true })" {
            repeating = true;
          })
          (mkBindOpts "j" "hl.dsp.window.resize({ x = 0, y = 20, relative = true })" {
            repeating = true;
          })
          (mkBindOpts "left" "hl.dsp.window.resize({ x = -20, y = 0, relative = true })" {
            repeating = true;
          })
          (mkBindOpts "right" "hl.dsp.window.resize({ x = 20, y = 0, relative = true })" {
            repeating = true;
          })
          (mkBindOpts "up" "hl.dsp.window.resize({ x = 0, y = -20, relative = true })" {
            repeating = true;
          })
          (mkBindOpts "down" "hl.dsp.window.resize({ x = 0, y = 20, relative = true })" {
            repeating = true;
          })
          (mkBind "escape" ''hl.dsp.submap("reset")'')
          (mkBind "return" ''hl.dsp.submap("reset")'')
        ];
      };

      vicinae = {
        enable = true;
        sessionTarget = "hyprland-session.target";
      };
    };
}
