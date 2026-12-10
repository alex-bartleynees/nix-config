{
  description = "NixOS configuration";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    wsl-vpnkit = {
      url =
        "https://github.com/sakai135/wsl-vpnkit/releases/download/v0.4.1/wsl-vpnkit.tar.gz?narHash=sha256-VXOG5AvI2snlicoGkqcgs2QTYCD9e7/i1lL7gXbAoLY%3D";
      flake = false;
    };

    vscode-server = { url = "github:nix-community/nixos-vscode-server"; };

    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    mac-app-util = {
      url = "github:hraban/mac-app-util";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    dotfiles = {
      url = "github:alex-bartleynees/dotfiles";
      flake = false;
    };

    mango = {
      url = "github:DreamMaoMao/mango";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    umbriel = {
      url = "github:noctalia-dev/umbriel/cachix";
      # Do not follow nixpkgs: umbriel must keep its locked nixpkgs to hit noctalia.cachix.org
    };

    noctalia = {
      url = "github:noctalia-dev/noctalia/cachix";
      # Do not follow nixpkgs: noctalia must keep its locked nixpkgs to hit noctalia.cachix.org
    };

    noctalia-plugins = {
      url = "github:noctalia-dev/official-plugins";
      flake = false;
    };

    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    netclaw = {
      url = "github:alex-bartleynees/netclaw-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    comview = {
      url = "github:alex-bartleynees/comview";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    wiki-agents = {
      url = "github:alex-bartleynees/wiki-llm-agents";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    rag-ai = {
      url = "github:alex-bartleynees/rag-ai";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    polaris = {
      url = "git+https://github.com/papi-ux/polaris?submodules=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs:
    let
      inherit (inputs) nixpkgs;
      lib = nixpkgs.lib;
      mkSystem = import ./lib/mk-system.nix { inherit inputs; };
      mkDarwinSystem = import ./lib/mk-darwin-system.nix { inherit inputs; };
      mkHomeConfig = import ./lib/mk-home-config.nix { inherit inputs; };
      allHosts = import ./hosts.nix { inherit inputs; };

      linuxHosts =
        lib.filterAttrs (name: config: !(config.isDarwin or false)) allHosts;
      darwinHosts =
        lib.filterAttrs (name: config: config.isDarwin or false) allHosts;

      microvmConfigs = lib.mapAttrs' (file: _:
        lib.nameValuePair (lib.removeSuffix ".nix" file)
        (import ./microvms/${file} { inherit inputs; }))
        (lib.filterAttrs (n: t: t == "regular" && lib.hasSuffix ".nix" n)
          (builtins.readDir ./microvms));
    in {
      nixosConfigurations =
        (lib.mapAttrs (name: config: mkSystem config) linuxHosts)
        // microvmConfigs;

      darwinConfigurations =
        lib.mapAttrs (name: config: mkDarwinSystem config) darwinHosts;

      # Standalone Home Manager configurations (non-NixOS hosts, e.g. Ubuntu).
      # Usage: home-manager switch --flake .#alexbn@linux
      homeConfigurations = {
        "alexbn@linux" = mkHomeConfig {
          username = "alexbn";
          gitConfig = {
            userName = "Alex Bartley Nees";
            userEmail = "alexbartleynees@gmail.com";
            workEmail = "alexander.nees@valocityglobal.com";
          };
        };

        "exedev@linux" = mkHomeConfig {
          username = "exedev";
          homeDirectory = "/home/exedev";
          userProfiles = [ "developer" "agent-tools" ];
          themeName = "gruvbox";
          gitConfig = {
            userName = "Alex Bartley Nees";
            userEmail = "alexbartleynees@gmail.com";
            workEmail = "alexander.nees@valocityglobal.com";
          };
          extraModules = [{
            claude-code.enableSandbox = lib.mkForce false;
            opencode.enableSandbox = lib.mkForce false;
            codex.enableSandbox = lib.mkForce false;

            services.t3 = {
              enable = true;
              enableLinger = true;
            };

            rex = {
              enable = true;
              enableLinger = true;
              tailnetListener.enable = true;
            };

            services.wiki-agents = {
              enable = true;
              browser.enable = true;
              enableLinger = true;
              vaults = [ "/home/exedev/Documents/obsidian-vault" ];
              port = 4320;
              watchPollMs = 2000; # SSHFS doesn't report file changes
            };
          }];
        };
      };
    };
}
