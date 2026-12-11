let
  parseRes = spec:
    let
      parts = builtins.split "@" spec;
      resPart = builtins.elemAt parts 0;
      fpsPart =
        if builtins.length parts >= 3 then builtins.elemAt parts 2 else "120";
      dims = builtins.split "x" resPart;
    in {
      width = builtins.fromJSON (builtins.elemAt dims 0);
      height = builtins.fromJSON (builtins.elemAt dims 2);
      refresh = builtins.fromJSON fpsPart;
    };
in {
  nixosConfig = { config, inputs, lib, pkgs, users, ... }:
    let
      cfg = config.gaming;
      pCfg = cfg.streaming.polaris;
      enabled = cfg.enable && cfg.streaming.enable && cfg.streaming.backend
        == "polaris";
      primaryUser = (builtins.head users).username;
      res = parseRes cfg.streaming.resolution;
      polarisPkg =
        pkgs.polaris-stream.override { cudaSupport = pCfg.cudaSupport; };
    in {
      imports = [
        inputs.polaris.nixosModules.default
        inputs.polaris.nixosModules.overlay
      ];

      options.gaming.streaming.polaris = {
        streamMode = lib.mkOption {
          type = lib.types.enum [ "gamescope_stream" "labwc" ];
          default = "gamescope_stream";
          description = "Polaris stream runtime mode";
        };

        preferVkDevice = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description =
            "Vulkan PCI vendor:device ID for Gamescope (e.g. 10de:2783)";
        };

        sdrContentNits = lib.mkOption {
          type = lib.types.ints.positive;
          default = 250;
          description = "SDR brightness in nits when streaming in HDR";
        };

        cudaSupport = lib.mkOption {
          type = lib.types.bool;
          default = config.nvidia.enable or false;
          description = "Build Polaris with CUDA/NVENC support";
        };

        environment = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          description = "Extra environment variables for Polaris units";
        };
      };

      config = lib.mkIf enabled {
        services.polaris = {
          enable = true;
          package = polarisPkg;
          users = [ primaryUser ];
          inherit (pCfg) streamMode preferVkDevice sdrContentNits;
          inherit (res) width height refresh;
          environment = { PROTON_ENABLE_WAYLAND = "0"; } // pCfg.environment;
        };
      };
    };

  homeConfig = { inputs, osConfig, lib, pkgs, username, ... }:
    let
      streaming = (osConfig.gaming or { }).streaming or { };
      pCfg = streaming.polaris or { };
      enabled = ((osConfig.gaming or { }).enable or false)
        && (streaming.enable or false)
        && ((streaming.backend or "sunshine") == "polaris")
        && builtins.elem username
        ((osConfig.services.polaris or { }).users or [ ]);
      res = parseRes (streaming.resolution or "2560x1440@120");
      polarisPkg = pkgs.polaris-stream.override {
        cudaSupport = pCfg.cudaSupport or false;
      };
    in {
      imports = [ inputs.polaris.homeModules.default ];

      config = lib.mkIf enabled {
        services.polaris = {
          enable = true;
          package = polarisPkg;
          inherit (pCfg) streamMode preferVkDevice sdrContentNits;
          inherit (res) width height refresh;
          environment = {
            PROTON_ENABLE_WAYLAND = "0";
          } // (pCfg.environment or { });
        };

        # Upstream polaris homeModule adds unwrapped pkgs.steam, shadowing NixOS's wrapped Steam (extraCompatPackages)
        home.packages =
          lib.optional ((osConfig.programs.steam or { }).enable or false)
          (lib.hiPrio osConfig.programs.steam.package);
      };
    };
}
