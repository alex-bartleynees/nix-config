{
  nixosConfig =
    {
      config,
      lib,
      pkgs,
      self,
      ...
    }:
    let
      paths = import "${self}/paths.nix" self;
      mkHostVms = import "${paths.microvmsLib}/microvm-host-vms.nix" { inherit lib; };
    in
    lib.mkIf config.profiles.gaming-workstation {
      # Inherit linux-desktop profile
      profiles.linux-desktop = true;

      # Gaming configuration
      gaming = {
        enable = true;
        streaming = {
          enable = true;
          backend = "polaris";
          gpu = "amd";
          adapter = "/dev/dri/by-path/pci-0000:11:00.0-render";
          resolution = "2560x1440@120";
          monitor = 0;
          virtualDisplay = "DP-3";
          polaris.preferVkDevice = "10de:2783";
        };
      };

      hardware.display = {
        edid.packages = [
          (pkgs.runCommand "tv-edid" { } ''
            install -Dm444 ${../hardware/edid/tv.bin} $out/lib/firmware/edid/tv.bin
          '')
        ];
        outputs."DP-3" = {
          edid = "tv.bin";
          mode = "e";
        };
      };

      boot.initrd.extraFirmwarePaths = [ "edid/tv.bin" ];

      # Load amdgpu in initrd so Plymouth gets native KMS immediately
      # instead of waiting for DeviceTimeout to fall back to simpledrm.
      boot.initrd.kernelModules = [ "amdgpu" ];

      # Nvidia GPU support with PRIME (AMD 9700X integrated + RTX 4070)
      nvidia = {
        enable = true;
        prime = {
          enable = true;
          mode = "offload"; # On-demand NVIDIA, powers down when idle to save power
          amdgpuBusId = "PCI:17:0:0"; # AMD Radeon Graphics (integrated with 9700X)
          nvidiaBusId = "PCI:1:0:0"; # NVIDIA RTX 4070
        };
      };

      # RGB lighting support
      rgb = {
        enable = true;
        motherboard = "amd";
        profile = "default";
        ramSupport = true;
        turnOffOnBoot = true;
      };

      # ZSA keyboard support
      voyager.enable = true;

      # Virtualization support
      virtualisation.enable = true;

      # MicroVM
      microvmHost = {
        enable = true;
        vms = mkHostVms [ "dev-vm" ];
      };

      # Monitoring and telemetry
      monitoring.enable = false;

      # Rex server
      rex.enable = true;

      # Work around Realtek RTL8852CE (rtw89_8852ce) firmware ps-mode / ASPM hangs
      boot.extraModprobeConfig = ''
        options rtw89_core disable_ps_mode=y
        options rtw89_pci disable_aspm_l1=y disable_aspm_l1ss=y
      '';

      # Pin RTL8852CE firmware to 0.27.129.4 (from linux-firmware 20261019).
      # 0.27.138.1 (linux-firmware 20261124) regresses WoWLAN resume ("failed to
      # disable wow" / "xtal si not ready"), wedging the PCIe card across warm
      # reboots until a cold power drain. Remove this pin once a newer firmware
      # fixes WoWLAN resume.
      hardware.firmware = [
        (lib.hiPrio (
          pkgs.runCommand "rtw8852c-firmware-0.27.129.4" { } ''
            mkdir -p $out/lib/firmware/rtw89
            cp ${
              pkgs.fetchurl {
                url = "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/20261019/rtw89/rtw8852c_fw-2.bin";
                hash = "sha256-kW6H0UcLzlQAcS9T1BmuaKD0TYWGcMV+EY1PCx2JxbQ=";
              }
            } $out/lib/firmware/rtw89/rtw8852c_fw-2.bin
          ''
        ))
      ];

      # Enable Wake-on-WLAN for WiFi (wlp7s0 / phy0)
      systemd.services.wowlan = {
        description = "Enable Wake on WLAN";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        script = ''
          ${pkgs.iw}/bin/iw phy phy0 wowlan enable magic-packet
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # Disable wake-up for Logitech USB Receiver (C548)
      services.udev.extraRules = ''
        # Disable wake-up for Logitech USB Receiver (C548)
        SUBSYSTEM=="usb", ATTRS{idVendor}=="046d", ATTRS{idProduct}=="c548", ATTR{power/wakeup}="disabled"
      '';

      # Syncthing - sync the Obsidian vault with the wsl and media hosts
      sops.secrets = {
        "syncthing/desktop/key" = {
          owner = "alexbn";
          group = "users";
          mode = "0400";
        };
        "syncthing/desktop/cert" = {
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
        identity.keyFile = config.sops.secrets."syncthing/desktop/key".path;
        identity.certFile = config.sops.secrets."syncthing/desktop/cert".path;
        gui.passwordFile = config.sops.secrets."syncthing/gui-password".path;
        settings = {
          gui.user = "alexbn";
          devices = {
            wsl.id = "ZMVBMAF-ECJRLYM-KBFUCH5-UN767I7-RSCOMVH-KHKDX7O-WEQ7FZX-EHIY5QC";
            media.id = "RQVTHCZ-YKZ5AE7-6RYLBJU-IOY3RTK-DNBO4Y3-5ECHJ3H-UTPF4O5-XDTRRQ2";
            android.id = "7YL7JYC-SPRWDET-MUI4UFO-FPUYPWQ-RNFBO4V-YDSOCAH-XVDAELW-IQOKGQJ";
          };
          folders."obsidian-vault" = {
            path = "/home/alexbn/Documents/obsidian-vault";
            devices = [
              "wsl"
              "media"
              "android"
            ];
          };
        };
      };
    };

  homeConfig =
    {
      osConfig,
      lib,
      pkgs,
      ...
    }:
    let
      monitors = osConfig.myConfig.monitors;
    in
    let
      primaryMonitor = builtins.head (builtins.filter (m: m.primary) monitors);
      virtualOutput = "DP-3";
      toKanshiOutput = m: {
        criteria = m.name;
        status = "enable";
        adaptiveSync = m.vrr;
      };
      disableOutput = name: {
        criteria = name;
        status = "disable";
      };
    in
    lib.mkIf osConfig.profiles.gaming-workstation (
      {
        services.kanshi = {
          enable = builtins.elem osConfig.myConfig.desktop [
            "mangowc"
            "sway"
            "river"
          ];
          settings = [
            {
              profile = {
                name = "coding";
                outputs = (map toKanshiOutput monitors) ++ [ (disableOutput virtualOutput) ];
              };
            }
            {
              profile = {
                name = "coding-single";
                outputs = [
                  (toKanshiOutput primaryMonitor)
                  (disableOutput virtualOutput)
                ];
              };
            }
            {
              profile = {
                name = "gaming";
                outputs = (map (m: disableOutput m.name) monitors) ++ [
                  {
                    criteria = virtualOutput;
                    status = "enable";
                    adaptiveSync = false;
                  }
                ];
              };
            }
            {
              profile = {
                name = "gaming-single";
                outputs = [
                  (disableOutput primaryMonitor.name)
                  {
                    criteria = virtualOutput;
                    status = "enable";
                    adaptiveSync = false;
                  }
                ];
              };
            }
          ];
        };

        home.packages = with pkgs; [ discord ];
      }
      // lib.optionalAttrs ((osConfig.myConfig.desktop or "") == "umbriel") {
        # All displays on this workstation are wired to the AMD iGPU; keep Umbriel off the
        # headless NVIDIA dGPU so wlroots avoids cross-GPU swapchains and the dGPU can sleep.
        programs.umbriel.settings.drm.ignored_pci_addresses = [ "0000:01:00.0" ];
      }
    );
}
