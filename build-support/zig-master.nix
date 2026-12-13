# Copyright (c) 2026 Bintis@Xiryn
# SPDX-License-Identifier: CC-BY-NC-ND-4.0
{ pkgs, src }:
(pkgs.zig_0_17.override { llvmPackages = pkgs.llvmPackages_23; }).overrideAttrs (o: {
  pname = "zig";
  version = "0.18.0-dev.1452+1261d08ff";
  inherit src;
  patches = [ ./zig-master.patch ];
  cmakeFlags = (o.cmakeFlags or [ ]) ++ [ "-DZIG_VERSION=0.18.0-dev.1452+1261d08ff" ];
  doCheck = false;
  doInstallCheck = false;
})
