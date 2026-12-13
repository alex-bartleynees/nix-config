let
  # The Obsidian vault lives on the Windows side so the Obsidian app can open
  # it as a normal local vault, and is bind-mounted into $HOME so agents get a
  # native Linux path. Both paths are the same files - there is only one copy.
  windowsVault = "/mnt/c/Users/AlexanderNees/Documents/obsidian-vault";
  wslVault = "/home/alexbn/Documents/obsidian-vault";
in
{
  nixosConfig =
    {
      config,
      lib,
      pkgs,
      users,
      inputs,
      ...
    }:
    {
      imports = [ inputs.nixos-wsl.nixosModules.wsl ];

      config = lib.mkIf config.profiles.wsl {
        # Use base profile for core services
        profiles.base = true;

        # WSL-specific configuration
        system.isWsl = true;

        # opencode from nixos-unstable segfaults at startup under WSL2 — the crash
        # is in glibc's ld.so while it loads the Bun-compiled binary
        # (https://github.com/anomalyco/opencode/issues/26846, root cause in
        # nixpkgs' bun: https://github.com/NixOS/nixpkgs/issues/520383). Re-running
        # patchelf on the finished binary rewrites the ELF layout cleanly and fixes
        # the load (verified on 1.17.12/13). Post-process the cache-fetched package
        # rather than overrideAttrs: a source rebuild can't even succeed on WSL2
        # (opencode's build script smoke-tests the fresh binary, which segfaults
        # before any fixup runs) and would forfeit the binary cache. bin/opencode
        # is a compiled C wrapper with the original out-path baked in; reusing the
        # original derivation name makes both store paths the same length, so the
        # self-reference can be retargeted with an in-place equal-length rewrite.
        # Drop this overlay once upstream is fixed.
        nixpkgs.overlays = [
          (final: prev: {
            opencode =
              final.runCommand prev.opencode.name
                {
                  nativeBuildInputs = [ final.patchelf ];
                  inherit (prev.opencode) meta;
                }
                ''
                  cp -a ${prev.opencode} $out
                  chmod -R u+w $out
                  find $out -type f -exec sed -i "s|${prev.opencode}|$out|g" {} +
                  patchelf --set-interpreter \
                    "$(patchelf --print-interpreter "$out/bin/.opencode-wrapped")" \
                    "$out/bin/.opencode-wrapped"
                '';
          })
        ];

        wsl = {
          enable = true;
          wslConf.automount.root = "/mnt";
          wslConf.interop.appendWindowsPath = true;
          wslConf.interop.enabled = true;
          wslConf.network.generateHosts = false;
          defaultUser = (builtins.head users).username;
          startMenuLaunchers = true;
          wslConf.boot.systemd = true;

          # Enable integration with Docker Desktop (needs to be installed)
          docker-desktop.enable = false;
        };

        # Enable wsl vpn kit - directory and files will be created by tmpfiles

        systemd.services.wsl-vpnkit = {
          enable = true;
          description = "wsl-vpnkit";
          after = [ "network.target" ];
          wantedBy = [ "multi-user.target" ];

          serviceConfig = {
            Type = "idle";
            Restart = "always";
            RestartSec = 10;
            KillMode = "mixed";
            Environment = [
              "VMEXEC_PATH=/etc/wsl-vpnkit/wsl-vm"
              "GVPROXY_PATH=/etc/wsl-vpnkit/wsl-gvproxy.exe"
            ];
            ExecStart = "/etc/wsl-vpnkit/wsl-vpnkit";
          };
        };

        services.rag-ai.backing = {
          enable = false;
          user = "alexbn";
        };

        services.ollama = {
          package = pkgs.ollama-vulkan;
          environmentVariables = {
            OLLAMA_VULKAN = "1";
            OLLAMA_IGPU_ENABLE = "1";
            LD_LIBRARY_PATH = "/usr/lib/wsl/lib";
            MESA_D3D12_DEFAULT_ADAPTER_NAME = "Intel";
            VK_DRIVER_FILES = "/run/opengl-driver/share/vulkan/icd.d/dzn_icd.x86_64.json";
          };
        };

        # Enable openssh server
        services.openssh = {
          enable = true;
        };

        # Programs
        programs.nix-ld = {
          enable = true;
          package = pkgs.nix-ld;
        };

        # VSCode remote workaround
        systemd.user = {
          paths.vscode-remote-workaround = {
            wantedBy = [ "default.target" ];
            pathConfig.PathChanged = "%h/.vscode-server/bin";
          };
          services.vscode-remote-workaround.script = ''
            for i in ~/.vscode-server/bin/*; do
              if [ -e $i/node ]; then
                echo "Fixing vscode-server in $i..."
                ln -sf ${pkgs.nodejs_22}/bin/node $i/node
              fi
            done
          '';
        };

        # Enable GPG agent with pinentry
        programs.gnupg.agent = {
          enable = true;
          pinentryPackage = pkgs.pinentry-curses;
          enableSSHSupport = true;
        };

        # Install pass and credential helpers system-wide
        environment.systemPackages = with pkgs; [
          pass
          gnupg
          docker-credential-helpers

          openssl
          zlib
          stdenv.cc.cc.lib

          #Packages for vpn kit
          iproute2
          iptables
          iputils
          dnsutils
        ];

        # Ensure proper environment variables
        environment.variables = {
          GPG_TTY = "$(tty)";
        };

        systemd.tmpfiles.rules = [
          # Create wsl-vpnkit directory and symlink files
          "d /etc/wsl-vpnkit 0755 root root -"
          "L+ /etc/wsl-vpnkit/wsl-vpnkit - - - - ${inputs.wsl-vpnkit}/app/wsl-vpnkit"
          "L+ /etc/wsl-vpnkit/wsl-vm - - - - ${inputs.wsl-vpnkit}/app/wsl-vm"
          "L+ /etc/wsl-vpnkit/wsl-gvproxy.exe - - - - ${inputs.wsl-vpnkit}/app/wsl-gvproxy.exe"
          # SSL certificates
          "L+ /etc/ssl/certs/mkcert-rootCA.pem - - - - /home/alexbn/.local/share/mkcert/rootCA.pem"
          "L+ /etc/ssl/certs/aspnet-fullchain.pem - - - - /mnt/c/Users/AlexanderNees/.aspnet/https/fullchain.pem"
        ];

        # Expose the Windows-side Obsidian vault at a native Linux path. nofail
        # and requires-mounts-for keep boot clean if /mnt/c is not up yet - it is
        # mounted by WSL's automount, not by systemd.
        fileSystems.${wslVault} = {
          device = windowsVault;
          fsType = "none";
          options = [
            "bind"
            "nofail"
            "x-systemd.requires-mounts-for=/mnt/c"
          ];
        };

        # Syncthing - sync the Obsidian vault with the desktop and media hosts
        sops.secrets = {
          "syncthing/wsl/key" = {
            owner = "alexbn";
            group = "users";
            mode = "0400";
          };
          "syncthing/wsl/cert" = {
            owner = "alexbn";
            group = "users";
            mode = "0400";
          };
          "syncthing/gui-password" = {
            owner = "alexbn";
            group = "users";
            mode = "0400";
          };
        };

        syncthing = {
          enable = true;
          user = "alexbn";
          group = "users";
          identity.keyFile = config.sops.secrets."syncthing/wsl/key".path;
          identity.certFile = config.sops.secrets."syncthing/wsl/cert".path;
          gui.passwordFile = config.sops.secrets."syncthing/gui-password".path;
          settings = {
            gui.user = "alexbn";
            devices = {
              desktop.id = "H5XLOT2-MRE2ZF7-5SM7FHW-Y56VK6Y-3H7B5LF-3DDYVZC-MP5R2GK-ZI4ZEQB";
              media.id = "RQVTHCZ-YKZ5AE7-6RYLBJU-IOY3RTK-DNBO4Y3-5ECHJ3H-UTPF4O5-XDTRRQ2";
            };
            folders."obsidian-vault" = {
              path = windowsVault;
              devices = [
                "desktop"
                "media"
              ];
              # drvfs has no working inotify, so syncthing's fs watcher is dead
              # here and it falls back to periodic rescans. The 3600s default
              # leaves a long blind window that shows up as sync conflicts.
              rescanIntervalS = 60;
            };
          };
        };
      };
    };

  homeConfig =
    { osConfig, lib, ... }:
    lib.mkIf osConfig.profiles.wsl {
      # Let the sandboxed agents work on the Obsidian vault, via either the
      # Windows path or the bind mount set up by the nixos config above.
      claude-code.workspaceDirs = [
        windowsVault
        wslVault
      ];
      opencode.workspaceDirs = [
        windowsVault
        wslVault
      ];

      claude-code.enableSandbox = lib.mkForce false;
      opencode.enableSandbox = lib.mkForce false;
      codex.enableSandbox = lib.mkForce false;

      services.wiki-agents = {
        enable = true;
        browser.enable = true;
        port = 4325;
      };

      services.rag-ai = {
        enable = false;
        docsDir = wslVault;
        port = 8010; # 8000 is left for dev servers
      };

      home.sessionVariables = {
        ASPNETCORE_Kestrel__Certificates__Default__Path = "/mnt/c/Users/AlexanderNees/.aspnet/https/gateway+7.p12";
        ASPNETCORE_Kestrel__Certificates__Default__Password = "changeit";
      };
    };
}
