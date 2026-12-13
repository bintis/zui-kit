# Copyright (c) 2026 Bintis@Xiryn
# SPDX-License-Identifier: MIT
{
  description = "zui-kit: reusable Zig UI toolkit on top of zui";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    zui = { url = "git+file:///home/bintis/Code/zui?ref=refs/tags/v0.1.4"; flake = false; };
  };

  outputs = { self, nixpkgs, zui }:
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
        in {
          default = pkgs.mkShell {
            nativeBuildInputs = [
              pkgs.zig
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
