# Game-streaming
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.gaming;

  desktopName = config.myConfig.desktop or "";
  hyprctlBin = if desktopName == "hyprland" then "${pkgs.hyprland}/bin/hyprctl" else "";
  kscreenDoctorBin =
    if desktopName == "kde" then "${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor" else "";

  sunshineDisplayMode =
    pkgs.writers.writePython3Bin "sunshine-display-mode"
      {
        flakeIgnore = [
          "E501"
          "W503"
        ];
      }
      ''
        import json
        import os
        from pathlib import Path
        import re
        import shutil
        import subprocess
        import sys

        DESKTOP = "${desktopName}"
        KANSHICTL = "${pkgs.kanshi}/bin/kanshictl"
        WLR_RANDR = "${pkgs.wlr-randr}/bin/wlr-randr"
        HYPRCTL = "${hyprctlBin}" or (shutil.which("hyprctl") or "")
        KSCREEN_DOCTOR = "${kscreenDoctorBin}" or (shutil.which("kscreen-doctor") or "")
        VIRTUAL_OUTPUT = "${
          if cfg.streaming.virtualDisplay != null then cfg.streaming.virtualDisplay else ""
        }"
        STATE_FILE = Path(
            os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
        ) / "sunshine-display-state.json"


        def ensure_wayland_env():
            runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
            cur = os.environ.get("WAYLAND_DISPLAY", "")
            if cur and (runtime / cur).exists():
                return
            for sock in sorted(runtime.glob("wayland-[0-9]*")):
                if sock.is_socket():
                    os.environ["WAYLAND_DISPLAY"] = sock.name
                    return


        def ensure_dbus_env():
            if os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
                return
            bus = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / "bus"
            if bus.is_socket():
                os.environ["DBUS_SESSION_BUS_ADDRESS"] = f"unix:path={bus}"


        def ensure_hyprland_env():
            ensure_wayland_env()
            runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
            cur = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
            if cur and (runtime / "hypr" / cur / ".socket.sock").exists():
                return
            hypr_dir = runtime / "hypr"
            if not hypr_dir.is_dir():
                return
            candidates = [
                p for p in hypr_dir.iterdir()
                if p.is_dir() and (p / ".socket.sock").exists()
            ]
            if candidates:
                newest = max(candidates, key=lambda p: p.stat().st_mtime)
                os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = newest.name


        def detect_backend():
            xdg = os.environ.get("XDG_CURRENT_DESKTOP", "").lower()
            if "hyprland" in xdg or DESKTOP == "hyprland":
                return "hyprland"
            if "kde" in xdg or os.environ.get("KDE_FULL_SESSION") or DESKTOP == "kde":
                return "kde"
            if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
                return "hyprland"
            return "wlroots"


        def run(*cmd):
            return subprocess.run(cmd, check=False, capture_output=True, text=True)


        def mode_hz(mode):
            r = float(mode["refresh"])
            return r / 1000.0 if r > 1000.0 else r


        def vrr_str(val):
            if isinstance(val, bool):
                return "enabled" if val else "disabled"
            enabled = str(val).lower() in ("enabled", "true", "on", "1")
            return "enabled" if enabled else "disabled"


        def hdr_requested():
            return os.environ.get("SUNSHINE_CLIENT_HDR", "").lower() in ("true", "1", "yes")


        def parse_default_res(spec):
            res_part, _, fps_part = spec.partition("@")
            w, _, h = res_part.partition("x")
            return int(w or 2560), int(h or 1440), float(fps_part or 120)


        def client_target():
            def_w, def_h, def_fps = parse_default_res("${cfg.streaming.resolution}")
            target_w = int(os.environ.get("SUNSHINE_CLIENT_WIDTH") or def_w)
            target_h = int(os.environ.get("SUNSHINE_CLIENT_HEIGHT") or def_h)
            target_fps = float(os.environ.get("SUNSHINE_CLIENT_FPS") or def_fps)
            return target_w, target_h, target_fps


        def pick_mode(modes, target_w, target_h, target_fps, cur_w, cur_h):
            def closest(cands):
                if not cands:
                    return None
                return min(cands, key=lambda m: abs(mode_hz(m) - target_fps))

            exact = [
                m for m in modes
                if m["width"] == target_w and m["height"] == target_h
                and abs(mode_hz(m) - target_fps) <= 1.0
            ]
            if exact:
                return closest(exact)

            same_res = [
                m for m in modes
                if m["width"] == cur_w and m["height"] == cur_h
                and abs(mode_hz(m) - target_fps) <= 1.0
            ]
            if same_res:
                return closest(same_res)

            any_fps = [
                m for m in modes if abs(mode_hz(m) - target_fps) <= 1.0
            ]
            if any_fps:
                return max(any_fps, key=lambda m: m["width"] * m["height"])

            return None


        # --- wlroots (MangoWC / Sway / River) ---


        def switch_kanshi(*profiles):
            for prof in profiles:
                if run(KANSHICTL, "switch", prof).returncode == 0:
                    return True
            return False


        def wlr_get_outputs():
            res = run(WLR_RANDR, "--json")
            if res.returncode != 0 or not res.stdout.strip():
                return []
            data = json.loads(res.stdout)
            if isinstance(data, list):
                return data
            return [{"name": k, **v} for k, v in data.items()]


        def wlr_save_state(outputs):
            if STATE_FILE.exists():
                return
            saved = []
            for o in outputs:
                if not o.get("enabled"):
                    continue
                cur = next((m for m in o.get("modes", []) if m.get("current")), None)
                if not cur:
                    continue
                saved.append({
                    "name": o["name"],
                    "width": cur["width"],
                    "height": cur["height"],
                    "refresh": mode_hz(cur),
                    "scale": o.get("scale", 1.0),
                    "adaptive_sync": vrr_str(o.get("adaptive_sync", False)),
                })
            if saved:
                STATE_FILE.write_text(json.dumps(saved))


        def wlr_start():
            ensure_wayland_env()
            before = wlr_get_outputs()
            wlr_save_state(before)

            switch_kanshi("gaming", "gaming-single")
            outputs = wlr_get_outputs()

            out = None
            if VIRTUAL_OUTPUT:
                out = next((o for o in outputs if o["name"] == VIRTUAL_OUTPUT), None)
            if not out:
                enabled = [o for o in outputs if o.get("enabled")]
                out = enabled[0] if enabled else None
            if not out:
                return

            name = out["name"]
            modes = out.get("modes", [])
            cur = next((m for m in modes if m.get("current")), modes[0] if modes else None)
            cur_w = cur["width"] if cur else 0
            cur_h = cur["height"] if cur else 0

            target_w, target_h, target_fps = client_target()

            cmd = [WLR_RANDR, "--output", name, "--on", "--adaptive-sync", "disabled"]
            chosen = pick_mode(modes, target_w, target_h, target_fps, cur_w, cur_h)
            if chosen:
                mode_str = (
                    f"{chosen['width']}x{chosen['height']}@{mode_hz(chosen)}Hz"
                )
                cmd += ["--mode", mode_str, "--scale", "1"]

            if VIRTUAL_OUTPUT and name == VIRTUAL_OUTPUT:
                for other in outputs:
                    if other["name"] != name and other.get("enabled"):
                        cmd += ["--output", other["name"], "--off"]

            run(*cmd)


        def wlr_stop():
            ensure_wayland_env()
            switch_kanshi("coding", "coding-single")
            if STATE_FILE.exists():
                saved = json.loads(STATE_FILE.read_text())
                cmd = [WLR_RANDR]
                for s in saved:
                    mode_str = f"{s['width']}x{s['height']}@{s['refresh']}Hz"
                    cmd += [
                        "--output", s["name"],
                        "--on",
                        "--mode", mode_str,
                        "--scale", str(s["scale"]),
                        "--adaptive-sync", s["adaptive_sync"],
                    ]
                if VIRTUAL_OUTPUT:
                    cmd += ["--output", VIRTUAL_OUTPUT, "--off"]
                if len(cmd) > 1:
                    run(*cmd)
                STATE_FILE.unlink(missing_ok=True)


        # --- Hyprland ---


        def hypr_parse_modes(raw_modes):
            parsed = []
            for s in raw_modes or []:
                m = re.match(r"^(\d+)x(\d+)@([0-9.]+)", s)
                if m:
                    parsed.append({
                        "width": int(m.group(1)),
                        "height": int(m.group(2)),
                        "refresh": float(m.group(3)),
                    })
            return parsed


        def hypr_eval(lua_code):
            return run(HYPRCTL, "eval", lua_code)


        def hypr_start():
            if not HYPRCTL:
                return
            ensure_hyprland_env()
            res = run(HYPRCTL, "monitors", "all", "-j")
            if res.returncode != 0 or not res.stdout.strip():
                return
            monitors = json.loads(res.stdout)

            out = None
            if VIRTUAL_OUTPUT:
                out = next((m for m in monitors if m["name"] == VIRTUAL_OUTPUT), None)
            if not out:
                active = [m for m in monitors if not m.get("disabled")]
                out = active[0] if active else None
            if not out:
                return

            name = out["name"]
            modes = hypr_parse_modes(out.get("availableModes", []))
            cur_w = int(out.get("width") or 0)
            cur_h = int(out.get("height") or 0)
            target_w, target_h, target_fps = client_target()

            chosen = pick_mode(modes, target_w, target_h, target_fps, cur_w, cur_h)
            if chosen:
                mode_str = f"{chosen['width']}x{chosen['height']}@{chosen['refresh']:.2f}"
            else:
                mode_str = f"{target_w}x{target_h}@{target_fps:g}"

            if hdr_requested():
                hypr_eval(
                    'hl.config({ render = { cm_auto_hdr = 0, cm_sdr_eotf = "gamma22force" } })'
                )
                color_opts = (
                    'bitdepth = 10, cm = "hdr", '
                    'sdr_min_luminance = 0.005, sdr_max_luminance = 250'
                )
            else:
                color_opts = 'bitdepth = 8, cm = "srgb"'

            hypr_eval(
                f'hl.monitor({{ output = "{name}", disabled = false, '
                f'mode = "{mode_str}", position = "auto", scale = 1, '
                f'vrr = 0, {color_opts} }})'
            )

            if VIRTUAL_OUTPUT and name == VIRTUAL_OUTPUT:
                check = run(HYPRCTL, "monitors", "-j")
                active_names = (
                    {m["name"] for m in json.loads(check.stdout)}
                    if check.returncode == 0 and check.stdout.strip()
                    else set()
                )
                if name in active_names:
                    for other in monitors:
                        if other["name"] != name and not other.get("disabled"):
                            hypr_eval(
                                f'hl.monitor({{ output = "{other["name"]}", disabled = true }})'
                            )
                    hypr_eval('hl.dispatch(hl.dsp.focus({ workspace = "name:gaming" }))')
                    hypr_eval(
                        'hl.dispatch(hl.dsp.window.move({ '
                        'workspace = "name:gaming", '
                        'window = "title:^(Steam Big Picture Mode)$" }))'
                    )
                    hypr_eval(
                        'hl.dispatch(hl.dsp.window.move({ '
                        'workspace = "name:gaming", '
                        'window = "class:^(steam_app_.*)$" }))'
                    )


        def hypr_stop():
            if not HYPRCTL:
                return
            ensure_hyprland_env()
            run(HYPRCTL, "reload")
            if VIRTUAL_OUTPUT:
                hypr_eval(f'hl.monitor({{ output = "{VIRTUAL_OUTPUT}", disabled = true }})')
            STATE_FILE.unlink(missing_ok=True)


        # --- KDE Plasma 6 (kscreen-doctor) ---


        KDE_ROTATION = {1: "none", 2: "left", 4: "inverted", 8: "right"}
        KDE_VRR = {0: "never", 1: "always", 2: "automatic"}


        def kde_get_outputs():
            res = run(KSCREEN_DOCTOR, "-j")
            if res.returncode != 0 or not res.stdout.strip():
                return []
            data = json.loads(res.stdout)
            return data.get("outputs", [])


        def kde_save_state(outputs):
            if STATE_FILE.exists():
                return
            saved = []
            for o in outputs:
                if not o.get("enabled"):
                    continue
                pos = o.get("pos") or {}
                saved.append({
                    "name": o["name"],
                    "mode_id": o.get("currentModeId"),
                    "x": int(pos.get("x", 0)),
                    "y": int(pos.get("y", 0)),
                    "scale": o.get("scale", 1.0),
                    "rotation": o.get("rotation", 1),
                    "vrrPolicy": o.get("vrrPolicy", 2),
                    "hdr": bool(o.get("hdr", False)),
                    "wcg": bool(o.get("wcg", False)),
                })
            if saved:
                STATE_FILE.write_text(json.dumps(saved))


        def kde_start():
            if not KSCREEN_DOCTOR:
                return
            ensure_wayland_env()
            ensure_dbus_env()
            outputs = kde_get_outputs()
            kde_save_state(outputs)

            out = None
            if VIRTUAL_OUTPUT:
                out = next(
                    (o for o in outputs if o["name"] == VIRTUAL_OUTPUT and o.get("connected")),
                    None,
                )
            if not out:
                enabled = [o for o in outputs if o.get("enabled")]
                out = enabled[0] if enabled else None
            if not out:
                return

            name = out["name"]
            modes = [
                {
                    "id": m["id"],
                    "width": m["size"]["width"],
                    "height": m["size"]["height"],
                    "refresh": float(m["refreshRate"]),
                }
                for m in out.get("modes", [])
                if m.get("size")
            ]
            cur = next((m for m in modes if m["id"] == out.get("currentModeId")), None)
            cur_w = cur["width"] if cur else 0
            cur_h = cur["height"] if cur else 0

            target_w, target_h, target_fps = client_target()
            chosen = pick_mode(modes, target_w, target_h, target_fps, cur_w, cur_h)

            args = [
                f"output.{name}.enable",
                f"output.{name}.position.0,0",
                f"output.{name}.scale.1",
                f"output.{name}.vrrpolicy.never",
            ]
            if chosen:
                args.append(f"output.{name}.mode.{chosen['id']}")
            if hdr_requested():
                args += [f"output.{name}.hdr.enable", f"output.{name}.wcg.enable"]
            else:
                args.append(f"output.{name}.hdr.disable")

            if VIRTUAL_OUTPUT and name == VIRTUAL_OUTPUT:
                for other in outputs:
                    if other["name"] != name and other.get("enabled"):
                        args.append(f"output.{other['name']}.disable")

            run(KSCREEN_DOCTOR, *args)


        def kde_stop():
            if not KSCREEN_DOCTOR:
                return
            ensure_wayland_env()
            ensure_dbus_env()
            if not STATE_FILE.exists():
                return
            saved = json.loads(STATE_FILE.read_text())
            args = []
            saved_names = set()
            for s in saved:
                name = s["name"]
                saved_names.add(name)
                args.append(f"output.{name}.enable")
                if s.get("mode_id"):
                    args.append(f"output.{name}.mode.{s['mode_id']}")
                args += [
                    f"output.{name}.position.{s['x']},{s['y']}",
                    f"output.{name}.scale.{s['scale']}",
                    f"output.{name}.rotation.{KDE_ROTATION.get(s.get('rotation', 1), 'none')}",
                    f"output.{name}.vrrpolicy.{KDE_VRR.get(s.get('vrrPolicy', 2), 'automatic')}",
                    f"output.{name}.hdr.{'enable' if s.get('hdr') else 'disable'}",
                    f"output.{name}.wcg.{'enable' if s.get('wcg') else 'disable'}",
                ]
            if VIRTUAL_OUTPUT and VIRTUAL_OUTPUT not in saved_names:
                args.append(f"output.{VIRTUAL_OUTPUT}.disable")
            if args:
                run(KSCREEN_DOCTOR, *args)
            STATE_FILE.unlink(missing_ok=True)


        backend = detect_backend()
        action = sys.argv[1] if len(sys.argv) > 1 else "start"

        if backend == "hyprland":
            hypr_stop() if action == "stop" else hypr_start()
        elif backend == "kde":
            kde_stop() if action == "stop" else kde_start()
        else:
            wlr_stop() if action == "stop" else wlr_start()
      '';

  streamingPrepCmd = [
    {
      do = "${sunshineDisplayMode}/bin/sunshine-display-mode start";
      undo = "${sunshineDisplayMode}/bin/sunshine-display-mode stop";
    }
  ];

  mkFifoRunner =
    {
      name,
      service,
      fifo,
      payload,
    }:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [
        pkgs.coreutils
        pkgs.systemd
      ];
      text = ''
        uid="$(id --user)"
        export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$uid}"
        export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
        systemctl --user is-active --quiet ${service} || systemctl --user start ${service}
        fifo="$XDG_RUNTIME_DIR/${fifo}"
        for _ in {1..30}; do
          [ -p "$fifo" ] && break
          sleep 0.1
        done
        printf '%s\n' "${payload}" > "$fifo"
      '';
    };

  steamRunUrl = mkFifoRunner {
    name = "steam-run-url";
    service = "steam-run-url-service.service";
    fifo = "steam-run-url.fifo";
    payload = "$1";
  };

  heroicRun = mkFifoRunner {
    name = "heroic-run";
    service = "heroic-run-service.service";
    fifo = "heroic-run.fifo";
    payload = "launch";
  };
in
{
  options.gaming = {
    # Enable gaming setup
    enable = lib.mkEnableOption "gaming setup";

    # Streaming options
    streaming = {
      enable = lib.mkEnableOption "game streaming";

      backend = lib.mkOption {
        type = lib.types.enum [
          "sunshine"
          "polaris"
        ];
        default = "sunshine";
        description = "Game streaming host backend (sunshine or polaris)";
      };

      gpu = lib.mkOption {
        type = lib.types.enum [
          "nvidia"
          "amd"
          "intel"
        ];
        default = "nvidia";
        description = "GPU to use for game streaming (nvidia, amd, intel)";
      };

      resolution = lib.mkOption {
        type = lib.types.str;
        default = "3840x2160@120";
        description = "Resolution for game streaming";
      };

      monitor = lib.mkOption {
        type = lib.types.int;
        default = 0;
        description = "Monitor to use for game streaming";
      };

      adapter = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "DRM adapter path for hardware encoding";
      };

      virtualDisplay = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Virtual DRM connector name to activate while streaming";
      };
    };

    # Moonlight options
    moonlight = {
      enable = lib.mkEnableOption "Moonlight game streaming";
    };

    # Steam options
    steam = {
      enable = lib.mkEnableOption "Steam with custom launch service";
    };
  };

  config = lib.mkMerge [
    # Base gaming config
    (lib.mkIf cfg.enable {
      programs.steam = {
        enable = true;
        extraCompatPackages = [ pkgs.proton-ge-bin ];
        remotePlay.openFirewall = true;
        dedicatedServer.openFirewall = true;
        localNetworkGameTransfers.openFirewall = true;
      };

      programs.gamemode = {
        enable = true;
        enableRenice = true;
      };

      environment.sessionVariables = {
        PROTON_ENABLE_WAYLAND = "1";
        PROTON_ENABLE_HDR = "1";
      };

      environment.systemPackages = [
        pkgs.heroic
        pkgs.gamescope
        pkgs.gamemode
        pkgs.wineWow64Packages.stable
        pkgs.winetricks
      ];
    })

    # Game streaming config (Sunshine)
    (lib.mkIf (cfg.enable && cfg.streaming.enable && cfg.streaming.backend == "sunshine") {
      services.sunshine = {
        enable = true;
        package = pkgs.sunshine.override {
          cudaSupport = cfg.streaming.gpu == "nvidia";
        };
        openFirewall = true;
        capSysAdmin = true;
        settings = {
          encoder =
            if cfg.streaming.gpu == "nvidia" then
              "nvenc"
            else if cfg.streaming.gpu == "amd" then
              "vaapi"
            else
              "libx264";
          adapter_name = cfg.streaming.adapter;
          capture = "kms";
          output_name = cfg.streaming.monitor;
          lan_encryption_mode = 0;
          hevc_mode = 0;
        }
        // lib.optionalAttrs (cfg.streaming.gpu == "amd") {
          vaapi_strict_rc_buffer = "disabled";
        };
        applications = {
          env = {
            PATH = "$(PATH):$(HOME)/.local/bin";
            XDG_SESSION_TYPE = "wayland";
            WLR_NO_HARDWARE_CURSORS = "1";
          }
          // lib.optionalAttrs (cfg.streaming.gpu == "nvidia") {
            CUDA_VISIBLE_DEVICES = "0";
            NVIDIA_VISIBLE_DEVICES = "all";
            __NV_PRIME_RENDER_OFFLOAD = "1";
            __GLX_VENDOR_LIBRARY_NAME = "nvidia";
            GBM_BACKEND = "nvidia-drm";
          };
          apps = [
            {
              name = "4k Desktop";
              prep-cmd = streamingPrepCmd;
              exclude-global-prep-cmd = "false";
              auto-detach = "true";
            }
            {
              name = "Steam Big Picture";
              prep-cmd = streamingPrepCmd;
              detached = [ "steam-run-url steam://open/bigpicture" ];
              exclude-global-prep-cmd = "false";
              auto-detach = "true";
              image-path = "steam.png";
            }
            {
              name = "Heroic Launcher";
              prep-cmd = streamingPrepCmd;
              detached = [ "heroic-run" ];
              exclude-global-prep-cmd = "false";
              auto-detach = "true";
            }
          ];
        };
      };

      security.wrappers.sunshine.capabilities = lib.mkForce "cap_sys_admin,cap_sys_nice+p";

      systemd.user.services.sunshine.path = [
        steamRunUrl
        heroicRun
      ];

      systemd.user.services.steam-run-url-service = {
        enable = true;
        description = "Listen and starts steam games by id";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        wants = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        environment = {
          PROTON_ENABLE_WAYLAND = "1";
          PROTON_ENABLE_HDR = "1";
        };
        serviceConfig = {
          Restart = "always";
          RestartSec = 1;
          KillMode = "process";
        };
        script = toString (
          pkgs.writers.writePython3 "steam-run-url-service" { } ''
            import os
            from pathlib import Path
            import subprocess

            pipe_path = Path(f'/run/user/{os.getuid()}/steam-run-url.fifo')
            pipe_path.parent.mkdir(parents=True, exist_ok=True)
            if not pipe_path.is_fifo():
                pipe_path.unlink(missing_ok=True)
                os.mkfifo(pipe_path, 0o600)
            while True:
                with pipe_path.open(encoding='utf-8') as pipe:
                    url = pipe.read().strip()
                    if url:
                        subprocess.Popen(['steam', url])
          ''
        );
        path = [ config.programs.steam.package ];
      };

      systemd.user.services.heroic-run-service = {
        enable = true;
        description = "Listen and starts heroic launcher";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        wants = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        environment = {
          PROTON_ENABLE_WAYLAND = "1";
          PROTON_ENABLE_HDR = "1";
        };
        serviceConfig = {
          Restart = "always";
          RestartSec = 1;
          KillMode = "process";
        };
        script = toString (
          pkgs.writers.writePython3 "heroic-run-service" { } ''
            import os
            from pathlib import Path
            import subprocess

            pipe_path = Path(f'/run/user/{os.getuid()}/heroic-run.fifo')
            pipe_path.parent.mkdir(parents=True, exist_ok=True)
            if not pipe_path.is_fifo():
                pipe_path.unlink(missing_ok=True)
                os.mkfifo(pipe_path, 0o600)
            while True:
                with pipe_path.open(encoding='utf-8') as pipe:
                    if pipe.read().strip():
                        subprocess.Popen(['heroic'])
          ''
        );
        path = [ pkgs.heroic ];
      };

      environment.systemPackages = [
        steamRunUrl
        heroicRun
      ];
    })

    # Moonlight config
    (lib.mkIf cfg.moonlight.enable {
      environment.systemPackages = [ pkgs.moonlight-qt ];
      networking.firewall = {
        enable = true;
        allowedTCPPortRanges = [
          {
            from = 47984;
            to = 47990;
          }
          {
            from = 48010;
            to = 48010;
          }
        ];
        allowedUDPPortRanges = [
          {
            from = 47998;
            to = 48002;
          }
          {
            from = 48010;
            to = 48010;
          }
        ];
      };
    })
  ];
}
