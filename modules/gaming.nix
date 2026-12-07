# Game-streaming
{ config, lib, pkgs, ... }:
let
  cfg = config.gaming;

  sunshineDisplayMode = pkgs.writers.writePython3Bin "sunshine-display-mode" {
    flakeIgnore = [ "E501" "W503" ];
  } ''
    import json
    import os
    from pathlib import Path
    import subprocess
    import sys

    KANSHICTL = "${pkgs.kanshi}/bin/kanshictl"
    WLR_RANDR = "${pkgs.wlr-randr}/bin/wlr-randr"
    VIRTUAL_OUTPUT = "${if cfg.streaming.virtualDisplay != null then cfg.streaming.virtualDisplay else ""}"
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


    def run(*cmd):
        return subprocess.run(cmd, check=False, capture_output=True, text=True)


    def switch_kanshi(*profiles):
        for prof in profiles:
            if run(KANSHICTL, "switch", prof).returncode == 0:
                return True
        return False


    def get_outputs():
        res = run(WLR_RANDR, "--json")
        if res.returncode != 0 or not res.stdout.strip():
            return []
        data = json.loads(res.stdout)
        if isinstance(data, list):
            return data
        return [{"name": k, **v} for k, v in data.items()]


    def mode_hz(mode):
        r = float(mode["refresh"])
        return r / 1000.0 if r > 1000.0 else r


    def vrr_str(val):
        if isinstance(val, bool):
            return "enabled" if val else "disabled"
        enabled = str(val).lower() in ("enabled", "true", "on", "1")
        return "enabled" if enabled else "disabled"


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


    def parse_default_res(spec):
        res_part, _, fps_part = spec.partition("@")
        w, _, h = res_part.partition("x")
        return int(w or 2560), int(h or 1440), float(fps_part or 120)


    def save_state(outputs):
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


    def start():
        ensure_wayland_env()
        before = get_outputs()
        save_state(before)

        switch_kanshi("gaming", "gaming-single")
        outputs = get_outputs()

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

        def_w, def_h, def_fps = parse_default_res("${cfg.streaming.resolution}")
        target_w = int(os.environ.get("SUNSHINE_CLIENT_WIDTH") or def_w)
        target_h = int(os.environ.get("SUNSHINE_CLIENT_HEIGHT") or def_h)
        target_fps = float(os.environ.get("SUNSHINE_CLIENT_FPS") or def_fps)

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


    def stop():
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


    if len(sys.argv) > 1 and sys.argv[1] == "stop":
        stop()
    else:
        start()
  '';

  streamingPrepCmd = [{
    do = "${sunshineDisplayMode}/bin/sunshine-display-mode start";
    undo = "${sunshineDisplayMode}/bin/sunshine-display-mode stop";
  }];
in {
  options.gaming = {
    # Enable gaming setup
    enable = lib.mkEnableOption "gaming setup";

    # Streaming options
    streaming = {
      enable = lib.mkEnableOption "game streaming with Sunshine";

      gpu = lib.mkOption {
        type = lib.types.enum [ "nvidia" "amd" "intel" ];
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
    moonlight = { enable = lib.mkEnableOption "Moonlight game streaming"; };

    # Steam options
    steam = { enable = lib.mkEnableOption "Steam with custom launch service"; };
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

      environment.systemPackages = [
        pkgs.heroic
        pkgs.gamescope
        pkgs.gamemode
        pkgs.wineWow64Packages.stable
        pkgs.winetricks
      ];
    })

    # Game streaming config
    (lib.mkIf (cfg.enable && cfg.streaming.enable) {
      services.sunshine = {
        enable = true;
        package = pkgs.sunshine.override {
          cudaSupport = cfg.streaming.gpu == "nvidia";
        };
        openFirewall = true;
        capSysAdmin = true;
        settings = {
          encoder = if cfg.streaming.gpu == "nvidia" then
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
        } // lib.optionalAttrs (cfg.streaming.gpu == "amd") {
          vaapi_strict_rc_buffer = "enabled";
        };
        applications = {
          env = {
            PATH = "$(PATH):$(HOME)/.local/bin";
            XDG_SESSION_TYPE = "wayland";
            WLR_NO_HARDWARE_CURSORS = "1";
          } // lib.optionalAttrs (cfg.streaming.gpu == "nvidia") {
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

      security.wrappers.sunshine.capabilities =
        lib.mkForce "cap_sys_admin,cap_sys_nice+p";

      systemd.user.services.sunshine.path = [
        (pkgs.writeShellApplication {
          name = "steam-run-url";
          text = ''
            echo "$1" > "/run/user/$(id --user)/steam-run-url.fifo"
          '';
          runtimeInputs = [ pkgs.coreutils ];
        })
        (pkgs.writeShellApplication {
          name = "heroic-run";
          text = ''
            echo "launch" > "/run/user/$(id --user)/heroic-run.fifo"
          '';
          runtimeInputs = [ pkgs.coreutils ];
        })
      ];

      #Steam launch service (bypasses Sunshine security wrapper issues)
      systemd.user.services.steam-run-url-service = {
        enable = true;
        description = "Listen and starts steam games by id";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        wants = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        serviceConfig.Restart = "on-failure";
        script = toString
          (pkgs.writers.writePython3 "steam-run-url-service" { } ''
            import os
            from pathlib import Path
            import subprocess

            pipe_path = Path(f'/run/user/{os.getuid()}/steam-run-url.fifo')
            try:
                pipe_path.parent.mkdir(parents=True, exist_ok=True)
                pipe_path.unlink(missing_ok=True)
                os.mkfifo(pipe_path, 0o600)
                while True:
                    with pipe_path.open(encoding='utf-8') as pipe:
                        subprocess.Popen(['steam', pipe.read().strip()])
            finally:
                pipe_path.unlink(missing_ok=True)
          '');
        path = [ pkgs.steam ];
      };

      #Heroic launch service (bypasses Sunshine security wrapper issues)
      systemd.user.services.heroic-run-service = {
        enable = true;
        description = "Listen and starts heroic launcher";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        wants = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        serviceConfig.Restart = "on-failure";
        script = toString (pkgs.writers.writePython3 "heroic-run-service" { } ''
          import os
          from pathlib import Path
          import subprocess

          pipe_path = Path(f'/run/user/{os.getuid()}/heroic-run.fifo')
          try:
              pipe_path.parent.mkdir(parents=True, exist_ok=True)
              pipe_path.unlink(missing_ok=True)
              os.mkfifo(pipe_path, 0o600)
              while True:
                  with pipe_path.open(encoding='utf-8') as pipe:
                      pipe.read().strip()
                      subprocess.Popen(['heroic'])
          finally:
              pipe_path.unlink(missing_ok=True)
        '');
        path = [ pkgs.heroic ];
      };

      # Helper scripts to easily launch Steam and Heroic
      environment.systemPackages = [
        (pkgs.writeShellApplication {
          name = "steam-run-url";
          text = ''
            echo "$1" > "/run/user/$(id --user)/steam-run-url.fifo"
          '';
          runtimeInputs = [ pkgs.coreutils ];
        })
        (pkgs.writeShellApplication {
          name = "heroic-run";
          text = ''
            echo "launch" > "/run/user/$(id --user)/heroic-run.fifo"
          '';
          runtimeInputs = [ pkgs.coreutils ];
        })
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

    (lib.mkIf (cfg.enable || cfg.moonlight.enable) {
      # Common gaming settings
      hardware.xpadneo.enable = true;
    })
  ];
}
