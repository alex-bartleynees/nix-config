{
  homeConfig =
    { config, lib, ... }:
    let
      cfg = config.direnv;
    in
    {
      options.direnv = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable direnv configuration.";
        };

        enableZshIntegration = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable direnv integration with Zsh.";
        };

        enableBashIntegration = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable direnv integration with Bash.";
        };

        enableNushellIntegration = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable direnv integration with Nushell.";
        };

        enableNixDirenv = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Enable nix-direnv for better caching.";
        };

        silent = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable silent mode, disabling direnv logging.";
        };

        layoutDirInCache = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Keep direnv/nix-direnv state in ~/.cache/direnv/layouts instead of
            each project's .direnv folder. Editor tooling (e.g. SharpLsp) follows
            .direnv/flake-inputs links into the nix store, which makes it watch
            and scan nixpkgs and find duplicate solution files.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        programs.direnv = {
          enable = true;
          enableZshIntegration = cfg.enableZshIntegration;
          enableBashIntegration = cfg.enableBashIntegration;
          enableNushellIntegration = cfg.enableNushellIntegration;
          nix-direnv.enable = cfg.enableNixDirenv;
          silent = cfg.silent;
          stdlib = lib.mkIf cfg.layoutDirInCache ''
            : "''${XDG_CACHE_HOME:="''${HOME}/.cache"}"
            declare -A direnv_layout_dirs
            direnv_layout_dir() {
                local hash path
                echo "''${direnv_layout_dirs[$PWD]:=$(
                    hash="$(sha1sum - <<< "$PWD" | head -c40)"
                    path="''${PWD//[^a-zA-Z0-9]/-}"
                    echo "''${XDG_CACHE_HOME}/direnv/layouts/''${hash}''${path}"
                )}"
            }
          '';
        };
      };
    };
}
