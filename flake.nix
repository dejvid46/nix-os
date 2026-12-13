{
  description = "Home-lab: NixOS na Raspberry Pi 4 (OpenCloud, AdGuard, step-ca, Tailscale)";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    nixos-hardware.inputs.nixpkgs.follows = "nixpkgs";

    agenix.url = "github:ryantm/agenix";
    agenix.inputs.nixpkgs.follows = "nixpkgs";

    nvf.url = "github:notashelf/nvf";
    nvf.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, agenix, nixos-hardware, ... }@inputs: {
    nixosConfigurations.pi = nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs; };
      modules = [
        ./hosts/pi/configuration.nix
        nixos-hardware.nixosModules.raspberry-pi-4
        agenix.nixosModules.default
      ];
    };
  };
}
