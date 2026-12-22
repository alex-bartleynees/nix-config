{
  nixosConfig =
    {
      config,
      lib,
      pkgs,
      inputs,
      ...
    }:
    let
      sleepTargets = [
        "suspend.target"
        "hibernate.target"
        "hybrid-sleep.target"
        "suspend-then-hibernate.target"
      ];
      physicalOutputs = map (m: m.name) config.myConfig.monitors;
      connectorHelpers = ''
        connected_outputs() {
          local output status
          for output in ${lib.escapeShellArgs physicalOutputs}; do
            for status in /sys/class/drm/card*-"$output"/status; do
              if [ -r "$status" ] && [ "$(<"$status")" = connected ]; then
                echo "$output"
                break
              fi
            done
          done
        }
      '';
      umbrielBin = "${config.programs.umbriel.package}/bin/umbriel";
    in
    {
      imports = [ inputs.umbriel.nixosModules.default ];

      programs.umbriel.enable = true;
      programs.xwayland.enable = true;

      qt.enable = true;

      xdg.portal = {
        enable = true;
        xdgOpenUsePortal = true;
      };

      environment.sessionVariables = {
        NIXOS_OZONE_WL = "1";
        XDG_SESSION_TYPE = "wayland";
        GTK_USE_PORTAL = "1";
        XCURSOR_SIZE = "24";
        XCURSOR_THEME = "Adwaita";
      };

      environment.systemPackages = with pkgs; [
        libsecret
        udiskie
        pulseaudio
        gsettings-desktop-schemas
        adwaita-icon-theme
      ];

      displayManager = {
        enable = true;
        autoLogin = {
          enable = true;
          command = "${config.programs.umbriel.package}/bin/start-umbriel";
        };
      };

      # DPMS-off before suspend to avoid wlroots swapchain commit failures on resume
      systemd.services.umbriel-pre-sleep = {
        description = "Turn off Umbriel displays before suspend";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = pkgs.writeShellScript "umbriel-pre-sleep" ''
            ${connectorHelpers}
            connected_outputs > /run/umbriel-before-sleep
            for sock in /run/user/*/umbriel-*.sock; do
              [ -S "$sock" ] || continue
              user="$(${pkgs.coreutils}/bin/stat -c '%U' "$sock" 2>/dev/null || true)"
              [ -n "$user" ] || continue
              ${pkgs.coreutils}/bin/timeout 3 \
                ${pkgs.util-linux}/bin/runuser -u "$user" -- \
                ${pkgs.coreutils}/bin/env UMBRIEL_SOCKET="$sock" \
                ${umbrielBin} msg dpms-off >/dev/null 2>&1 || true
            done
          '';
        };
      };

      # Bounce VT on resume if wlroots fails DRM swapchain commit (noctalia-dev/umbriel#660)
      systemd.services.umbriel-resume-recovery = {
        description = "Recover Umbriel displays after DRM swapchain failure on resume";
        after = sleepTargets;
        wantedBy = sleepTargets;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = pkgs.writeShellScript "umbriel-resume-recovery" ''
            run_umbriel() {
              local sock="$1"
              shift
              local user
              user="$(${pkgs.coreutils}/bin/stat -c '%U' "$sock" 2>/dev/null || true)"
              [ -n "$user" ] || return 1
              ${pkgs.coreutils}/bin/timeout 3 \
                ${pkgs.util-linux}/bin/runuser -u "$user" -- \
                ${pkgs.coreutils}/bin/env UMBRIEL_SOCKET="$sock" \
                ${umbrielBin} "$@"
            }

            has_commit_failure() {
              local since="$1"
              local logs
              logs="$(${pkgs.systemd}/bin/journalctl -b -t umbriel --since "$since" --no-pager -q || true)"
              if printf '%s\n' "$logs" | ${pkgs.gnugrep}/bin/grep -qE "output '[^']+': failed to commit configured state"; then
                return 0
              fi
              local swapchain_fails
              swapchain_fails="$(printf '%s\n' "$logs" | ${pkgs.gnugrep}/bin/grep -cE "Swapchain for output '[^']+' failed test" || true)"
              [ "''${swapchain_fails:-0}" -ge 3 ]
            }

            ${connectorHelpers}
            streaming_active() {
              ${pkgs.jq}/bin/jq -e --argjson physical ${lib.escapeShellArg (builtins.toJSON physicalOutputs)} \
                'any(.[] | select(.enabled); .name as $n | $physical | index($n) == null)' <<< "$1" >/dev/null
            }

            wake_outputs() {
              local sock output state
              for sock in /run/user/*/umbriel-*.sock; do
                [ -S "$sock" ] || continue
                state="$(run_umbriel "$sock" outputs --json)" || state="[]"
                streaming_active "$state" && continue
                while read -r output; do
                  if ${pkgs.jq}/bin/jq -e --arg name "$output" 'any(.[]; .name == $name and .enabled == false)' <<< "$state" >/dev/null; then
                    run_umbriel "$sock" msg output-enable "$output"
                  fi
                  run_umbriel "$sock" msg dpms-on "$output" || true
                done < <(connected_outputs)
              done
            }

            has_umbriel=0
            for sock in /run/user/*/umbriel-*.sock; do
              if [ -S "$sock" ]; then
                has_umbriel=1
                break
              fi
            done
            [ "$has_umbriel" -eq 1 ] || exit 0

            # Wait for stable connections, even with one monitor.
            before=""
            if [ -r /run/umbriel-before-sleep ]; then
              before="$(</run/umbriel-before-sleep)"
            fi
            since="$(${pkgs.coreutils}/bin/date -d '6 seconds ago' '+%Y-%m-%d %H:%M:%S')"
            current="$(connected_outputs)"
            for poll in 1 2 3 4; do
              ${pkgs.coreutils}/bin/sleep 1
              previous="$current"
              current="$(connected_outputs)"
              if [ "$poll" -ge 2 ] && [ -n "$current" ] && [ "$current" = "$previous" ]; then
                break
              fi
            done

            if [ -n "$current" ] && [ "$before" != "$current" ]; then
              echo "Display connections changed during sleep: [$before] -> [$current]"
              for sock in /run/user/*/umbriel-*.sock; do
                [ -S "$sock" ] || continue
                state="$(run_umbriel "$sock" outputs --json)" || continue
                if ! streaming_active "$state"; then
                  run_umbriel "$sock" msg config-reload
                fi
              done
            fi
            wake_outputs
            ${pkgs.coreutils}/bin/sleep 2
            if ! has_commit_failure "$since"; then
              exit 0
            fi

            orig_vt="$(${pkgs.kbd}/bin/fgconsole 2>/dev/null || true)"
            case "$orig_vt" in
              ""|*[!0-9]*) exit 0 ;;
            esac

            bounce_vt=8
            if [ "$orig_vt" = "$bounce_vt" ]; then
              bounce_vt=7
            fi

            for attempt in 1 2; do
              echo "umbriel-resume-recovery: DRM commit failure detected after resume (attempt $attempt); bouncing VT $orig_vt -> $bounce_vt -> $orig_vt"
              ${pkgs.kbd}/bin/chvt "$bounce_vt" || exit 0
              ${pkgs.coreutils}/bin/sleep 1.5
              check_since="$(${pkgs.coreutils}/bin/date '+%Y-%m-%d %H:%M:%S')"
              ${pkgs.kbd}/bin/chvt "$orig_vt" || true
              ${pkgs.coreutils}/bin/sleep 2
              wake_outputs
              if ! has_commit_failure "$check_since"; then
                exit 0
              fi
            done

            since="$(${pkgs.coreutils}/bin/date '+%Y-%m-%d %H:%M:%S.%6N')"
            ${pkgs.coreutils}/bin/sleep 5
            logs="$(${pkgs.systemd}/bin/journalctl -b -t umbriel --since "$since" -o cat --no-pager -q)"
            while read -r output; do
              failures="$(${pkgs.gnugrep}/bin/grep -Fc "Swapchain for output '$output' failed test" <<< "$logs" || true)"
              [ "$failures" -ge 3 ] || continue
              for sock in /run/user/*/umbriel-*.sock; do
                [ -S "$sock" ] || continue
                state="$(run_umbriel "$sock" outputs --json)" || continue
                ${pkgs.jq}/bin/jq -e --arg name "$output" 'any(.[]; .enabled and .name == $name)' <<< "$state" >/dev/null || continue

                streaming_active "$state" && continue
                echo "Persistent swapchain failures on $output, resetting output"
                if ${pkgs.jq}/bin/jq -e --arg name "$output" --arg connected "$(connected_outputs)" \
                  'any(.[]; .enabled and .name != $name and (.name as $n | $connected | split("\n") | index($n) != null))' <<< "$state" >/dev/null; then
                  run_umbriel "$sock" msg output-disable "$output"
                  ${pkgs.coreutils}/bin/sleep 1
                  run_umbriel "$sock" msg output-enable "$output" || run_umbriel "$sock" msg config-reload
                else
                  run_umbriel "$sock" msg dpms-off "$output"
                  ${pkgs.coreutils}/bin/sleep 1
                  run_umbriel "$sock" msg config-reload
                fi
                run_umbriel "$sock" msg dpms-on "$output" || wake_outputs
              done
            done < <(connected_outputs)
          '';
        };
      };

      system.nixos.tags = [ "umbriel" ];
    };

  homeConfig =
    {
      pkgs,
      lib,
      config,
      inputs,
      osConfig,
      ...
    }:
    let
      theme = osConfig.myConfig.theme;
      monitors = osConfig.myConfig.monitors;
      colors = theme.themeColors;
      virtualDisplay = osConfig.gaming.streaming.virtualDisplay or null;

      toTransform = t: if t == 0 then "normal" else toString (360 - t);

      generatedOutputs =
        (builtins.listToAttrs (
          map (m: {
            name = m.name;
            value = {
              enabled = true;
              focus_at_startup = m.primary;
              mode = "${toString m.width}x${toString m.height}@${toString m.refresh}";
              position = [
                m.x
                m.y
              ];
              scale = m.scale;
              transform = toTransform m.transform;
              vrr = if m.vrr then "fullscreen" else "disabled";
              tearing = m.vrr;
              hdr = if m.hdr then "auto" else "off";
            };
          }) monitors
        ))
        // lib.optionalAttrs (virtualDisplay != null) {
          ${virtualDisplay} = {
            enabled = false;
          };
        };

      workspaceBinds = builtins.listToAttrs (
        lib.concatMap (
          i:
          let
            key = toString (if i == 10 then 0 else i);
          in
          [
            {
              name = "Mod+${key}";
              value = "workspace-switch --index ${toString i}";
            }
            {
              name = "Mod+Shift+${key}";
              value = "window-move-to-workspace --index ${toString i}";
            }
          ]
        ) (lib.range 1 10)
      );
    in
    {
      imports = [
        ./common/linux-desktop.nix
        inputs.umbriel.homeModules.default
        inputs.noctalia.homeModules.default
      ];

      # Noctalia provides the bar, launcher, notifications, wallpaper, idle, and lock screen
      waybar.enable = lib.mkForce false;
      dunst.enable = lib.mkForce false;

      udiskie.enable = true;

      # Stylix automatically provides Noctalia's custom palette, polarity, font_family,
      # opacities, and wallpaper.default.path via its built-in noctalia target.
      programs.noctalia = {
        enable = true;
        # Stylix maps base16 slots the same way for every scheme; use the theme's own accents instead
        customPalettes.stylix.dark = {
          mPrimary = lib.mkForce colors.active_border;
          mSecondary = lib.mkForce colors.locked_active;
          mOnSurface = lib.mkForce colors.text;
          mOutline = lib.mkForce colors.inactive_border;
        };
        settings = {
          wallpaper.enabled = true;
          lockscreen = {
            enabled = true;
            lock_before_suspend = true;
            transition = [ "fade" ];
            transition_duration = 300;
          };
          idle = {
            behavior_order = [
              "lock"
              "screen-off"
              "lock-and-suspend"
            ];
            behavior = {
              lock = {
                enabled = true;
                timeout = 300;
                action = "lock";
              };
              screen-off = {
                enabled = true;
                timeout = 600;
                action = "screen_off";
              };
              lock-and-suspend = {
                enabled = true;
                timeout = 1800;
                action = "lock_and_suspend";
              };
            };
          };
          plugins = {
            enabled = [ "noctalia/umbriel-companion" ];
            source = [
              {
                name = "official";
                kind = "path";
                location = "${inputs.noctalia-plugins}";
                enabled = true;
              }
            ];
          };
          widget = {
            umbriel-layout = {
              type = "noctalia/umbriel-companion:bar";
              show_layout_name = true;
            };
            cpu = {
              type = "sysmon";
              stat = "cpu_usage";
              show_value = true;
              visualization = "none";
            };
            ram = {
              type = "sysmon";
              stat = "ram_pct";
              show_value = true;
              visualization = "none";
            };
            disk = {
              type = "sysmon";
              stat = "disk_used_pct";
              path = "/";
              show_value = true;
              visualization = "none";
            };
          };
          bar.default = {
            start = [
              "launcher"
              "wallpaper"
              "workspaces"
              "umbriel-layout"
            ];
            center = [ "clock" ];
            end = [
              "media"
              "group:sysmon"
              "tray"
              "notifications"
              "clipboard"
              "network"
              "bluetooth"
              "volume"
              "brightness"
              "battery"
              "control-center"
              "session"
            ];
            capsule_group = [
              {
                id = "sysmon";
                enabled = true;
                members = [
                  "cpu"
                  "ram"
                  "disk"
                ];
              }
            ];
          };
        };
      };

      programs.umbriel = {
        enable = true;
        package = null; # Installed system-wide via nixosConfig
        settings = {
          general = {
            mod_key = "Alt";
            autostart = [ "noctalia" ];
            show_cheatsheet = false;
            xwayland = true;
            xwayland_native_resolution = true;
            xwayland_xsettings = true;
          };

          appearance = {
            prefer_no_csd = true;
            border_width = 3;
            corner_radius = 5;
            blur = {
              enabled = true;
              optimized = true;
              passes = 2;
              radius = 3;
              noise = 2.0e-2;
              brightness = 0.9;
              contrast = 0.9;
              saturation = 1.1;
            };
          };

          colors = {
            shadow = "#0000007F";
            border = {
              focused = "${colors.active_border}FF";
              unfocused = "${colors.inactive_border}FF";
            };
          };

          layout = {
            mode = "scrolling";
            gap = 10;
            extent_presets = [
              0.333
              0.5
              0.667
              1.0
            ];
            scrolling.default_extent_fraction = 1.0;
          };

          input = {
            keyboard = {
              layout = "us";
              repeat_rate = 25;
              repeat_delay = 600;
              numlock_toggle = true;
            };
            touchpad = {
              enabled = true;
              tap = true;
              natural_scroll = true;
            };
            focus = {
              follows_mouse = "sloppy";
            };
          };

          output = generatedOutputs;

          window_rule = [
            { blur = true; }
            {
              match.app_id = "^dev\\.noctalia\\.Noctalia$";
              default_floating = true;
              default_floating_size_px = {
                width = 1020;
                height = 900;
              };
            }
            {
              match.app_id = "^dev\\.noctalia\\.UmbrielSharePicker$";
              default_floating = true;
              default_floating_size_px = {
                width = 800;
                height = 600;
              };
            }
            {
              match.app_id = "^dev\\.noctalia\\.UmbrielShortcuts$";
              default_floating = true;
              default_floating_size_px = {
                width = 940;
                height = 640;
              };
            }
            {
              match.title = "^(Picture-in-Picture|Picture in picture)$";
              default_floating = true;
              default_maximize = false;
              default_position = {
                x = 20;
                y = 20;
                anchor = "bottom_right";
              };
            }
            {
              match.title = "^notificationtoasts_.+_desktop";
              default_position = {
                x = 0;
                y = 0;
                anchor = "bottom_right";
              };
              default_focused = false;
              default_pinned = true;
            }
            {
              match.app_id = "^steam_app_.*$";
              default_fullscreen = true;
              vrr = "always";
              tearing = true;
            }
            {
              match.app_id = "nngceckbapebfimnlniiiahkandclblb";
              default_floating = true;
              default_floating_size_px = {
                width = 400;
                height = 600;
              };
            }
            {
              match.title = "^(Bitwarden|_crx_nngceckbapebfimnlniiiahkandclblb|Extension: \\(Bitwarden.*)$";
              default_floating = true;
              default_floating_size_px = {
                width = 400;
                height = 600;
              };
            }
          ];

          layer_rule = [
            {
              match.namespace = ''^noctalia-(bar-[^"]+|notification|dock|panel|attached-panel|osd|desktop-widget-[^"]*)$'';
              blur = true;
              blur_ignore_alpha = 0.4;
              blur_popups = true;
            }
            {
              match.namespace = "^noctalia-(notification|dock|panel|attached-panel|osd)$";
              blur_optimized = false;
            }
          ];

          keybinds = {
            # Applications & Noctalia shell
            "Mod+T" = {
              action = "spawn ghostty";
              repeat = false;
            };
            "Mod+Return" = {
              action = "spawn ghostty";
              repeat = false;
            };
            "Mod+B" = {
              action = "spawn brave";
              repeat = false;
            };
            "Mod+C" = {
              action = "spawn code";
              repeat = false;
            };
            "Mod+Space" = "spawn noctalia msg panel-toggle launcher";
            "Mod+D" = "spawn noctalia msg panel-toggle launcher";
            "Mod+Shift+P" = "spawn noctalia msg panel-toggle session";
            "Mod+N" = "spawn noctalia msg panel-toggle control-center";

            # Lock screen & screenshot
            "Mod+Ctrl+L" = "spawn noctalia msg session lock";
            "Mod+P" = ''spawn grim -g "$(slurp -d)" - | wl-copy'';

            # Audio, media & brightness (routed through Noctalia OSDs)
            "XF86AudioRaiseVolume" = {
              action = "spawn noctalia msg volume-up";
              allow_when_locked = true;
            };
            "XF86AudioLowerVolume" = {
              action = "spawn noctalia msg volume-down";
              allow_when_locked = true;
            };
            "XF86AudioMute" = {
              action = "spawn noctalia msg volume-mute";
              allow_when_locked = true;
              repeat = false;
            };
            "XF86AudioMicMute" = {
              action = "spawn wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle";
              allow_when_locked = true;
              repeat = false;
            };
            "XF86AudioPlay" = {
              action = "spawn noctalia msg media toggle";
              allow_when_locked = true;
              repeat = false;
            };
            "XF86AudioNext" = {
              action = "spawn noctalia msg media next";
              allow_when_locked = true;
            };
            "XF86AudioPrev" = {
              action = "spawn noctalia msg media previous";
              allow_when_locked = true;
            };
            "XF86MonBrightnessUp" = {
              action = "spawn noctalia msg brightness-up";
              allow_when_locked = true;
            };
            "XF86MonBrightnessDown" = {
              action = "spawn noctalia msg brightness-down";
              allow_when_locked = true;
            };

            # Window management
            "Mod+Q" = {
              action = "window-close";
              repeat = false;
            };
            "Mod+F" = {
              action = "window-toggle-fullscreen";
              repeat = false;
            };
            "Mod+Shift+F" = {
              action = "window-toggle-maximize";
              repeat = false;
            };
            "Mod+Shift+Space" = {
              action = "window-toggle-floating";
              repeat = false;
            };
            "Mod+W" = {
              action = "column-toggle-tabbed";
              repeat = false;
            };
            "Mod+Shift+W" = {
              action = "column-toggle-tab-bar";
              repeat = false;
            };
            "Mod+BracketLeft" = "column-focus-tab-previous";
            "Mod+BracketRight" = "column-focus-tab-next";
            "Mod+Shift+BracketLeft" = "column-move-tab-previous";
            "Mod+Shift+BracketRight" = "column-move-tab-next";
            "Mod+O" = {
              action = "overview-toggle";
              repeat = false;
            };

            # Focus movement (Vi & arrow keys)
            "Mod+H" = "window-focus-left";
            "Mod+J" = "window-focus-down";
            "Mod+K" = "window-focus-up";
            "Mod+L" = "window-focus-right";
            "Mod+Left" = "window-focus-left";
            "Mod+Down" = "window-focus-down";
            "Mod+Up" = "window-focus-up";
            "Mod+Right" = "window-focus-right";

            # Move windows & columns (Vi & arrow keys)
            "Mod+Shift+H" = "column-move-left";
            "Mod+Shift+J" = "window-move-down";
            "Mod+Shift+K" = "window-move-up";
            "Mod+Shift+L" = "column-move-right";
            "Mod+Shift+Left" = "column-move-left";
            "Mod+Shift+Down" = "window-move-down";
            "Mod+Shift+Up" = "window-move-up";
            "Mod+Shift+Right" = "column-move-right";

            # Move window to other monitor
            "Mod+Ctrl+Left" = "window-move-to-output-left";
            "Mod+Ctrl+Right" = "window-move-to-output-right";

            # Layout & column controls
            "Mod+R" = "workspace-set-layout toggle";
            "Mod+A" = "workspace-set-layout scrolling";
            "Mod+E" = "workspace-set-layout dwindle";
            "Mod+S" = "workspace-set-layout master";
            "Mod+M" = "workspace-set-layout stacking";
            "Mod+Comma" = "window-consume-left";
            "Mod+Period" = "window-consume-right";
            "Mod+Minus" = "window-modify-primary-extent -0.05";
            "Mod+Equal" = "window-modify-primary-extent +0.05";
            "Mod+Tab" = "window-cycle-primary-extent";
            "Mod+Shift+Tab" = "window-cycle-primary-extent-back";

            # Mouse wheel & drag scrolling (Mod = Alt)
            "Mod+WheelUp" = "window-focus-left";
            "Mod+WheelDown" = "window-focus-right";
            "Mod+WheelLeft" = "window-focus-left";
            "Mod+WheelRight" = "window-focus-right";
            "Mod+Shift+WheelUp" = "column-move-left";
            "Mod+Shift+WheelDown" = "column-move-right";
            "Mod+MouseMiddle" = "layout-scroll-drag";

            # Scratchpad
            "Mod+Z" = "scratchpad-toggle";
            "Mod+Shift+Z" = {
              action = "window-toggle-scratchpad";
              repeat = false;
            };

            # Session & config
            "Mod+I" = {
              action = "cheatsheet-toggle";
              repeat = false;
            };
            "Mod+Shift+C" = "config-reload";
            "Mod+Shift+E" = "session-quit";
            "Mod+Shift+Escape" = {
              action = "shortcuts-inhibit-toggle";
              allow_when_inhibited = true;
              repeat = false;
            };
          }
          // workspaceBinds;
        };
      };
    };
}
