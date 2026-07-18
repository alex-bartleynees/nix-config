{ inputs, ... }: {
  modules.microvmHost = { config, lib, self, ... }: {
    imports = [ inputs.microvm.nixosModules.host ];
    microvm.vms = lib.mapAttrs (name: vm: {
      flake = self;
      inherit (vm) autostart;
    }) config.microvmHost.vms;
  };
}
