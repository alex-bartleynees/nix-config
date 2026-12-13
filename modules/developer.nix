{
  homeConfig =
    {
      inputs,
      config,
      lib,
      pkgs,
      osConfig,
      userProfiles ? [ ],
      ...
    }:
    let
      theme = osConfig.myConfig.theme;
      cfg = config.developer;
      skillserverPull = pkgs.stdenv.mkDerivation {
        pname = "skillserver-pull";
        version = "1.0";
        src = ../scripts/skillserver-pull.sh;
        dontUnpack = true;
        nativeBuildInputs = [ pkgs.makeWrapper ];
        installPhase = "install -Dm755 $src $out/bin/skillserver-pull";
        postFixup = ''
          wrapProgram $out/bin/skillserver-pull \
            --prefix PATH : ${
              lib.makeBinPath [
                pkgs.curl
                pkgs.jq
                pkgs.unzip
              ]
            }
        '';
      };
    in
    {
      options.developer = {
        enable = lib.mkEnableOption "Developer configuration";
      };

      config = lib.mkMerge [
        (lib.mkIf (builtins.elem "developer" userProfiles) {
          developer.enable = true;
        })
        (lib.mkIf cfg.enable {
          neovim = {
            enable = true;
          };

          shell = {
            enable = true;
            defaultShell = "zsh";
            enableZsh = true;
            enableFish = false;
            enableNushell = false;
            enableTmux = true;
            enableZellij = false;
            zellijTheme = theme.zellijTheme or "tokyo-night-dark";
          };

          git = {
            enable = true;
          };

          direnv = {
            enable = true;
          };

          services.ssh-agent.enable = true;

          distrobox = {
            enable = pkgs.stdenv.hostPlatform.isLinux;
          };

          claude-code = {
            enable = true;
            enableSandbox = false;
          };

          opencode = {
            enable = true;
            enableSandbox = false;
          };

          codex = {
            enable = true;
            enableSandbox = false;
          };

          home.packages = with pkgs; [
            (vim-full.customize {
              name = "vim";
              vimrcConfig.customRC = ''
                source $VIMRUNTIME/defaults.vim
                set clipboard=unnamedplus
              '';
            })
            skillserverPull
            autossh
            antigravity-cli
            python3
            nodejs_26
          ];

          programs.yazi = {
            enable = true;
            shellWrapperName = "y";
          };
        })
      ];
    };
}
