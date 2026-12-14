let
  parseRes =
    spec:
    let
      parts = builtins.split "@" spec;
      resPart = builtins.elemAt parts 0;
      fpsPart = if builtins.length parts >= 3 then builtins.elemAt parts 2 else "120";
      dims = builtins.split "x" resPart;
    in
    {
      width = builtins.fromJSON (builtins.elemAt dims 0);
      height = builtins.fromJSON (builtins.elemAt dims 2);
      refresh = builtins.fromJSON fpsPart;
    };

  # Force Polaris onto its persistent systemd-inhibit fallback (dbus-send disconnects immediately)
  wrapPolaris =
    pkgs: polarisPkg:
    let
      dbusSendShim = pkgs.writeShellScriptBin "dbus-send" ''
        for arg in "$@"; do
          if [ "$arg" = "org.freedesktop.ScreenSaver.Inhibit" ]; then
            exit 1
          fi
        done
        exec ${pkgs.dbus}/bin/dbus-send "$@"
      '';
    in
    pkgs.symlinkJoin {
      name = "${polarisPkg.name}-inhibit-fix";
      paths = [ polarisPkg ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        rm "$out/bin/polaris"
        makeWrapper "${polarisPkg}/bin/polaris" "$out/bin/polaris" \
          --prefix PATH : "${dbusSendShim}/bin" \
          --suffix PATH : "${pkgs.systemd}/bin:${pkgs.coreutils}/bin"
      '';
      meta = (polarisPkg.meta or { }) // {
        mainProgram = "polaris";
      };
    };
in
{
  nixosConfig =
    {
      config,
      inputs,
      lib,
      pkgs,
      users,
      ...
    }:
    let
      cfg = config.gaming;
      pCfg = cfg.streaming.polaris;
      enabled = cfg.enable && cfg.streaming.enable && cfg.streaming.backend == "polaris";
      primaryUser = (builtins.head users).username;
      res = parseRes cfg.streaming.resolution;
      polarisPkg = wrapPolaris pkgs (pkgs.polaris-stream.override { cudaSupport = pCfg.cudaSupport; });
    in
    {
      imports = [
        inputs.polaris.nixosModules.default
        inputs.polaris.nixosModules.overlay
      ];

      options.gaming.streaming.polaris = {
        streamMode = lib.mkOption {
          type = lib.types.enum [
            "gamescope_stream"
            "labwc"
          ];
          default = "gamescope_stream";
          description = "Polaris stream runtime mode";
        };

        preferVkDevice = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Vulkan PCI vendor:device ID for Gamescope (e.g. 10de:2783)";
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
          environment = {
            PROTON_ENABLE_WAYLAND = "0";
          }
          // pCfg.environment;
        };
      };
    };

  homeConfig =
    {
      config,
      inputs,
      osConfig,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      streaming = (osConfig.gaming or { }).streaming or { };
      pCfg = streaming.polaris or { };
      enabled =
        ((osConfig.gaming or { }).enable or false)
        && (streaming.enable or false)
        && ((streaming.backend or "sunshine") == "polaris")
        && builtins.elem username ((osConfig.services.polaris or { }).users or [ ]);
      res = parseRes (streaming.resolution or "2560x1440@120");
      polarisPkg = wrapPolaris pkgs (
        pkgs.polaris-stream.override {
          cudaSupport = pCfg.cudaSupport or false;
        }
      );
      shadowedPackages = [
        pkgs.util-linux
      ]
      ++ lib.optional ((osConfig.programs.steam or { }).enable or false) pkgs.steam;
      filterHomePackages =
        value:
        if (value._type or null) == "if" then
          value // { content = filterHomePackages value.content; }
        else if (value._type or null) == "merge" then
          value // { contents = map filterHomePackages value.contents; }
        else if value ? home && value.home ? packages && builtins.isList value.home.packages then
          value
          // {
            home = value.home // {
              packages = lib.filter (p: !(builtins.elem p shadowedPackages)) value.home.packages;
            };
          }
        else
          value;

      # Strip util-linux and plain pkgs.steam so they don't shadow system login/Steam
      polarisHomeModule =
        {
          config,
          lib,
          pkgs,
          ...
        }@args:
        let
          upstream = inputs.polaris.homeModules.default args;
        in
        upstream // { config = filterHomePackages upstream.config; };
    in
    {
      imports = [ polarisHomeModule ];

      config = lib.mkIf enabled {
        services.polaris = {
          enable = true;
          package = polarisPkg;
          inherit (pCfg) streamMode preferVkDevice sdrContentNits;
          inherit (res) width height refresh;
          environment = {
            PROTON_ENABLE_WAYLAND = "0";
          }
          // (pCfg.environment or { });
        };

        assertions = [
          {
            assertion = !(lib.any (p: builtins.elem p config.home.packages) shadowedPackages);
            message = "polaris: util-linux or plain pkgs.steam leaked into home.packages; update polarisHomeModule filter";
          }
        ];
      };
    };
}
