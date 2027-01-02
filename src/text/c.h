// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
#include <freetype/freetype.h>
#include <freetype/ftmm.h>
#include <freetype/ftoutln.h>
#include <freetype/ftmodapi.h>
#include <hb.h>
#include <hb-ot.h>
#if !defined(_WIN32) && !defined(__APPLE__) && !defined(__ANDROID__)
#include <fontconfig/fontconfig.h>
#endif
