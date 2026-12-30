// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
const std = @import("std");
const Build = std.Build;
const Target = Build.ResolvedTarget;
const Mode = std.builtin.OptimizeMode;

pub fn pictures(b: *Build, target: Target, mode: Mode) ?*Build.Step.Compile {
    const packages = [_]?*Build.Dependency{
        b.lazyDependency("zlib", .{}),
        b.lazyDependency("libpng", .{}),
        b.lazyDependency("libjpeg_turbo", .{}),
    };
    const zlib = packages[0] orelse return null;
    const png = packages[1] orelse return null;
    const jpeg = packages[2] orelse return null;
    const module = create(b, target, mode);
    module.addIncludePath(zlib.path(""));
    module.addCSourceFiles(.{ .root = zlib.path(""), .files = &zlib_files });
    const config = b.addWriteFiles();
    _ = config.addCopyFile(png.path("scripts/pnglibconf.h.prebuilt"), "pnglibconf.h");
    module.addIncludePath(config.getDirectory());
    module.addIncludePath(png.path(""));
    module.addCSourceFiles(.{
        .root = png.path(""),
        .files = &png_files,
        .flags = &.{"-DPNG_ARM_NEON_OPT=0"},
    });
    addJpeg(b, module, target, jpeg);
    return b.addLibrary(.{ .name = "zui-pictures", .root_module = module });
}

pub const Text = struct { library: *Build.Step.Compile, headers: [2]Build.LazyPath };

pub fn text(b: *Build, target: Target, mode: Mode) ?Text {
    const packages = [_]?*Build.Dependency{
        b.lazyDependency("freetype", .{}),
        b.lazyDependency("harfbuzz", .{}),
    };
    const freetype = packages[0] orelse return null;
    const harfbuzz = packages[1] orelse return null;
    const headers = [2]Build.LazyPath{ freetype.path("include"), harfbuzz.path("src") };
    const module = create(b, target, mode);
    module.link_libcpp = true;
    for (headers) |path| module.addIncludePath(path);
    module.addCSourceFiles(.{
        .root = freetype.path("src"),
        .files = &freetype_files,
        .flags = &.{"-DFT2_BUILD_LIBRARY"},
    });
    module.addCSourceFile(.{
        .file = harfbuzz.path("src/harfbuzz.cc"),
        .flags = &harfbuzz_flags,
    });
    const library = b.addLibrary(.{ .name = "zui-text", .root_module = module });
    return .{ .library = library, .headers = headers };
}

pub fn notices(b: *Build, kit: *Build, dir: []const u8) void {
    for ([_][2][]const u8{
        .{ "zlib", "LICENSE" },
        .{ "libpng", "LICENSE" },
        .{ "libjpeg_turbo", "LICENSE.md" },
        .{ "libjpeg_turbo", "README.ijg" },
        .{ "libjpeg_turbo", "src/spng/LICENSE" },
    }) |entry| {
        const package = kit.lazyDependency(entry[0], .{}) orelse continue;
        const kept = b.pathJoin(&.{ dir, entry[0], entry[1] });
        const file = package.path(entry[1]);
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(file, .prefix, kept).step);
    }
}

fn create(b: *Build, target: Target, mode: Mode) *Build.Module {
    return b.createModule(.{
        .target = target,
        .optimize = mode,
        .link_libc = true,
        .sanitize_c = .off,
        .pic = true,
    });
}

fn addJpeg(
    b: *Build,
    module: *Build.Module,
    target: Target,
    jpeg: *Build.Dependency,
) void {
    const version = "3.2.1";
    module.addConfigHeader(b.addConfigHeader(.{
        .style = .{ .cmake = jpeg.path("src/jconfig.h.in") },
    }, .{
        .JPEG_LIB_VERSION = 62,
        .VERSION = version,
        .LIBJPEG_TURBO_VERSION_NUMBER = 3002001,
        .C_ARITH_CODING_SUPPORTED = true,
        .D_ARITH_CODING_SUPPORTED = true,
    }));
    module.addConfigHeader(b.addConfigHeader(.{
        .style = .{ .cmake = jpeg.path("src/jconfigint.h.in") },
    }, .{
        .BUILD = "zig",
        .HIDDEN = "",
        .INLINE = "__inline__ __attribute__((always_inline))",
        .THREAD_LOCAL = "__thread",
        .CMAKE_PROJECT_NAME = "libjpeg-turbo",
        .VERSION = version,
        .SIZE_T = target.result.ptrBitWidth() / 8,
        .SIMD_ARCHITECTURE = "NONE",
        .C_ARITH_CODING_SUPPORTED = true,
        .D_ARITH_CODING_SUPPORTED = true,
    }));
    module.addConfigHeader(b.addConfigHeader(.{
        .style = .{ .cmake = jpeg.path("src/jversion.h.in") },
    }, .{ .COPYRIGHT_YEAR = "1991-2026" }));
    module.addCSourceFiles(.{
        .root = jpeg.path("src"),
        .files = &jpeg_files,
        .flags = &jpeg_flags,
    });
    for (jpeg_depths) |entry| for (entry.names) |name| for (entry.depths) |depth| {
        const wrapper = b.fmt("src/wrapper/{s}-{d}.c", .{ name, depth });
        module.addCSourceFile(.{ .file = jpeg.path(wrapper), .flags = &jpeg_flags });
    };
}

const zlib_files = [_][]const u8{
    "adler32.c", "compress.c", "crc32.c", "deflate.c", "inffast.c",
    "inflate.c", "inftrees.c", "trees.c", "zutil.c",
};

const png_files = [_][]const u8{
    "png.c",      "pngerror.c", "pngget.c",   "pngmem.c",   "pngpread.c",
    "pngread.c",  "pngrio.c",   "pngrtran.c", "pngrutil.c", "pngset.c",
    "pngtrans.c", "pngwio.c",   "pngwrite.c", "pngwtran.c", "pngwutil.c",
};

const jpeg_files = [_][]const u8{
    "jaricom.c",   "jcapimin.c",  "jcarith.c",  "jchuff.c",      "jcicc.c",
    "jcinit.c",    "jclhuff.c",   "jcmarker.c", "jcmaster.c",    "jcomapi.c",
    "jcparam.c",   "jcphuff.c",   "jctrans.c",  "jdapimin.c",    "jdarith.c",
    "jdatadst.c",  "jdatasrc.c",  "jdhuff.c",   "jdicc.c",       "jdinput.c",
    "jdlhuff.c",   "jdmarker.c",  "jdmaster.c", "jdphuff.c",     "jdtrans.c",
    "jerror.c",    "jfdctflt.c",  "jmemmgr.c",  "jmemnobs.c",    "jpeg_nbits.c",
    "turbojpeg.c", "transupp.c",  "rdbmp.c",    "jdatadst-tj.c", "jdatasrc-tj.c",
    "wrbmp.c",     "spng/spng.c",
};

const jpeg_flags = [_][]const u8{
    "-DBMP_SUPPORTED",
    "-DPNG_SUPPORTED",
    "-DPPM_SUPPORTED",
    "-DSPNG_STATIC",
};

const jpeg_depths = [_]struct { names: []const []const u8, depths: []const u8 }{
    .{
        .names = &.{
            "jcapistd", "jccolor", "jcdiffct", "jclossls", "jcmainct", "jcprepct", "jcsample",
            "jdapistd", "jdcolor", "jddiffct", "jdlossls", "jdmainct", "jdpostct", "jdsample",
            "jutils",   "rdpng",   "rdppm",    "wrpng",    "wrppm",
        },
        .depths = &.{ 8, 12, 16 },
    },
    .{
        .names = &.{
            "jccoefct", "jcdctmgr", "jdcoefct", "jddctmgr", "jdmerge", "jfdctfst", "jfdctint",
            "jidctflt", "jidctfst", "jidctint", "jidctred", "jquant1", "jquant2",
        },
        .depths = &.{ 8, 12 },
    },
};

const freetype_files = [_][]const u8{
    "autofit/autofit.c",   "base/ftbase.c",       "base/ftbbox.c",     "base/ftbdf.c",
    "base/ftbitmap.c",     "base/ftcid.c",        "base/ftdebug.c",    "base/ftfstype.c",
    "base/ftgasp.c",       "base/ftglyph.c",      "base/ftgxval.c",    "base/ftinit.c",
    "base/ftmm.c",         "base/ftotval.c",      "base/ftpatent.c",   "base/ftpfr.c",
    "base/ftstroke.c",     "base/ftsynth.c",      "base/ftsystem.c",   "base/fttype1.c",
    "base/ftwinfnt.c",     "bdf/bdf.c",           "cff/cff.c",         "cid/type1cid.c",
    "gzip/ftgzip.c",       "lzw/ftlzw.c",         "pcf/pcf.c",         "pfr/pfr.c",
    "psaux/psaux.c",       "pshinter/pshinter.c", "psnames/psnames.c", "raster/raster.c",
    "sdf/sdf.c",           "sfnt/sfnt.c",         "smooth/smooth.c",   "svg/svg.c",
    "truetype/truetype.c", "type1/type1.c",       "type42/type42.c",   "winfonts/winfnt.c",
};

const harfbuzz_flags = [_][]const u8{
    "-std=c++17",
    "-fno-exceptions",
    "-fno-rtti",
    "-fno-threadsafe-statics",
    "-fvisibility-inlines-hidden",
    "-DHAVE_ATEXIT=1",
    "-DHB_NO_PRAGMA_GCC_DIAGNOSTIC_ERROR",
};
