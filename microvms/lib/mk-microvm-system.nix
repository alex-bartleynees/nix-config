{ inputs }:
{
  hostName,
  username ? "alexbn",
  homeDirectory ? "/home/${username}",
  stateVersion ? "25.05",
  extraVolumes ? [ ],
  extraShares ? [ ],
  extraModules ? [ ],
  additionalUserProfiles ? { },
  generateAgeKey ? false,
  homeVolumeSize ? 40960,
  rwStoreSize ? 20480,
  mem ? 4096,
  vcpu ? 4,
}:
let
  inherit (inputs) nixpkgs;
  self = inputs.self;
  lib = nixpkgs.lib;
  paths = import "${self}/paths.nix" self;
  moduleUtils = import "${paths.lib}/module-utils.nix" { inherit lib self; };
  hmModule = import "${paths.lib}/home-manager.nix" {
    inherit
      inputs
      self
      username
      homeDirectory
      additionalUserProfiles
      ;
  };
  coreModules = moduleUtils.importAllNixFiles paths.modules;
  profileModules = moduleUtils.importAllNixFiles paths.profiles;
  pkgs = import nixpkgs {
    system = "x86_64-linux";
    config.allowUnfree = true;
  };
  theme = import "${paths.themes}/tokyo-night.nix" { inherit inputs pkgs; };

  vmNetwork =
    (import "${paths.microvmsLib}/microvm-network.nix" { inherit lib; } (
      import "${paths.microvmsLib}/microvm-vms.nix"
    )).${hostName};

  base = import "${paths.microvmsLib}/microvm-base.nix" {
    inherit hostName mem vcpu;
    inherit (vmNetwork)
      ipAddress
      tapId
      mac
      gateway
      ;
    sshHostKeysDir = "/home/${username}/.config/microvm/${hostName}/ssh-host-keys";
    extraVolumes = [
      {
        image = "home.img";
        mountPoint = "/home/${username}";
        size = homeVolumeSize;
        fsType = "ext4";
        autoCreate = true;
      }
      {
        image = "nix-rw-store.img";
        mountPoint = "/nix/.rw-store";
        size = rwStoreSize;
        fsType = "ext4";
        autoCreate = true;
      }
    ]
    ++ extraVolumes;
    inherit extraShares;
  };

  shared =
    { lib, pkgs, ... }:
    {
      system.stateVersion = stateVersion;
      nixpkgs.config.allowUnfree = true;

      myConfig = {
        inherit theme;
        desktop = "none";
        monitors = [ ];
        systemProfiles = [ ];
      };

      # Same uid as the host user so virtiofs shares are writable.
      users.users.${username}.uid = 1000;

      systemd.tmpfiles.rules = [ "z /home/${username} 0755 ${username} users - -" ];
      systemd.services.systemd-tmpfiles-setup = {
        after = [ "home-${username}.mount" ];
        requires = [ "home-${username}.mount" ];
      };

      sops.age.keyFile = lib.mkForce "/var/lib/sops-nix/age-key.txt";

      # Only the public key is left world-readable, for adding to .sops.yaml.
      systemd.services.sops-age-key-bootstrap = lib.mkIf generateAgeKey {
        description = "Generate ${hostName} sops age key if missing";
        wantedBy = [ "multi-user.target" ];
        after = [ "var.mount" ];
        requires = [ "var.mount" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          set -euo pipefail
          mkdir -p /var/lib/sops-nix
          if [ ! -s /var/lib/sops-nix/age-key.txt ]; then
            ${pkgs.age}/bin/age-keygen -o /var/lib/sops-nix/age-key.txt
          fi
          ${pkgs.age}/bin/age-keygen -y /var/lib/sops-nix/age-key.txt \
            > /var/lib/sops-nix/age-key.pub
          chmod 644 /var/lib/sops-nix/age-key.pub
        '';
      };

      home-manager.users.${username} = {
        claude-code.enableSandbox = lib.mkForce false;
        opencode.enableSandbox = lib.mkForce false;
        codex.enableSandbox = lib.mkForce false;
        shell.enableAtuin = lib.mkForce false;
      };
    };
in
nixpkgs.lib.nixosSystem {
  system = "x86_64-linux";
  specialArgs = {
    inherit inputs self;
    users = [ { inherit username homeDirectory; } ];
  };
  modules = [
    inputs.microvm.nixosModules.microvm
    inputs.home-manager.nixosModules.home-manager
    inputs.vscode-server.nixosModules.default
    "${paths.lib}/custom-options.nix"
    "${paths.lib}/locale.nix"
    "${paths.users}/${username}.nix"
    hmModule
    base
    shared
  ]
  ++ coreModules
  ++ profileModules
  ++ extraModules;
}
