# Copyright (c) 2026 Bintis@Xiryn
# SPDX-License-Identifier: MIT
{
  description = "zui-kit: reusable Zig UI toolkit on top of zui";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-zig.url = "github:NixOS/nixpkgs/f9a75f41be3a74eab55d3a7679d34ad6cc0da977";
    zig-src = { url = "github:ziglang/zig/1261d08ffd93df457a6d2cb3b07df343228b3a39"; flake = false; };
    zui = { url = "git+file:///home/bintis/Code/zui?ref=refs/tags/v0.1.4"; flake = false; };
  };

  outputs = { self, nixpkgs, nixpkgs-zig, zig-src, zui }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = nixpkgs.lib.genAttrs systems;
    in {
      lib = {
        freetype = import ./build-support/freetype.nix;
        harfbuzz = import ./build-support/harfbuzz.nix;
        zigCross = import ./build-support/zig-cross.nix;
      };
      devShells = forAll (system:
        let
          pkgs = import nixpkgs { inherit system; };
          freetype = import ./build-support/freetype.nix { inherit pkgs; };
          harfbuzz = import ./build-support/harfbuzz.nix { inherit pkgs; };
          zig = import ./build-support/zig-master.nix {
            pkgs = nixpkgs-zig.legacyPackages.${system};
            src = zig-src;
          };
        in {
          default = pkgs.mkShell {
            nativeBuildInputs = [
              zig
              pkgs.pkg-config
              pkgs.wayland-scanner
            ];
            buildInputs = [
              pkgs.wayland
              pkgs.wayland-protocols
              pkgs.wlr-protocols
              pkgs.libxkbcommon
              pkgs.vulkan-headers
              pkgs.vulkan-loader
              pkgs.freetype
              pkgs.harfbuzz
              pkgs.fontconfig
              pkgs.libpng
              pkgs.libjpeg_turbo
              pkgs.zlib
            ];
            ZUI_ROOT = "${zui}";
            ZUI_VULKAN_INCLUDE = "${pkgs.vulkan-headers}/include";
            ZUI_FREETYPE = "${freetype}";
            ZUI_HARFBUZZ = "${harfbuzz}";
          };
        });
    };
}
