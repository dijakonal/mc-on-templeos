// HolyGL — an OpenGL-style software 3D pipeline for TempleOS, in HolyC.
//
// Eye-space convex polygons in, perspective-correct textured pixels out.
// Features: z-buffer (free-order submission), per-pixel perspective-
// correct texture mapping through a fixed-point reciprocal table,
// per-pixel distance fog, alpha blending, backface-free submission,
// and a true-color 128x128 texture atlas with 16 pre-shaded light
// copies (level 15 = full bright, loaded from ::/Downloads/ATLAS.BIN
// when the ISO carries one; otherwise the classic shade-ramp path).
// No hardware, no drivers: this is the softpipe of HolyC.
//
// Depth convention: the z-buffer stores 4096/eye_z (fixed point) —
// larger values are nearer.  The same quantity drives the perspective
// divide and the fog lookup, so one interpolation serves three jobs.
//
// HGL_HOST: the Linux hcc bench (src/HGL_TEST.HC) defines this to hide
// the game-glue section, which needs TempleOS file I/O and the game's
// face arrays.

#ifndef ATLAS_W
#define ATLAS_W 128
#endif

F64  hgl_focal;                        // projection focal length in pixels
I64  hgl_w, hgl_h, hgl_stride;
U32 *hgl_fb;                           // target framebuffer
I32 *hgl_z;                            // z-buffer, 4096/eye_z per pixel
U32  hgl_fog_col;                      // current fog color
U8  *hgl_fog_lut;                      // fog amount 0..255 by 4096/eye_z slot
U32 *hgl_inv;                          // 2^30 / w reciprocal table
U32 *hgl_atlas;                        // true-color atlas, 16 light copies

// Per-face draw state, set by the caller right before HGLRaster.  These
// stay OUT of the argument list on purpose: TempleOS HolyC delivers
// garbage for arguments beyond the first few register-passed ones (the
// historical wild-jump crash and flat-shade bug both came from a 12-arg
// call), so the rasterizer takes exactly six.
U32 *hgl_ramp;                         // 16-entry shade ramp (fallback)
U8  *hgl_texels;                       // 256 shade-index texels (fallback)
U32 *hgl_atlas_p;                      // atlas tile base, selected light copy
I64 hgl_atlas_stride;                  // atlas row stride in texels
I64 hgl_alpha;                         // face alpha (fallback path)
I64 hgl_fogt;                          // face fog amount 0..255
I64 *hgl_cur_uu;                       // per-vertex U (4096-fixed), current face
I64 *hgl_cur_vv;                       // per-vertex V (4096-fixed), current face
U32 *hgl_mip;                          // 8x8 box-filtered mip of every tile
U32 *hgl_mip_p;                        // current face's tile in the mip bank
I64 hgl_shift;                         // UV fixed-point shift: 8 main, 9 mip

// Zero the z-buffer.  MemSet on TempleOS; plain loop on the hcc bench.
U0 HGLClearZ()
{
#ifdef HGL_HOST
  I64 q, n;
  n = hgl_w * hgl_h;
  for (q = 0; q < n; q++) hgl_z[q] = 0;
#else
  MemSet(hgl_z, 0, hgl_w * hgl_h * 4);
#endif
}

U0 HGLSetProjection(F64 focal)
{
  hgl_focal = focal;
}

// One-time init: buffers, reciprocal table, and the fog AMOUNT table.
// Fog amounts only depend on depth; set the color per frame with
// HGLSetFog.  start/span are eye-space distances.
U0 HGLInit(U32 *fb, I64 w, I64 h, I64 stride, F64 start, F64 span)
{
  I64 q;
  F64 z, fogt;
  hgl_fb = fb;
  hgl_w = w;
  hgl_h = h;
  hgl_stride = stride;
  hgl_z = MAlloc(w * h * 4);
  hgl_fog_lut = MAlloc(65536);
  hgl_inv = MAlloc(65537 * 4);
  hgl_atlas = 0;                       // until HGLLoadAtlas succeeds
  hgl_mip = 0;
  hgl_mip_p = 0;
  hgl_shift = 8;
  hgl_atlas_p = 0;
  hgl_atlas_stride = 16;
  hgl_alpha = 255;
  hgl_fogt = 0;
  hgl_inv[0] = 0x40000000;
  for (q = 1; q <= 65536; q++) hgl_inv[q] = 0x40000000 / q;
  for (q = 1; q < 65536; q++) {
    z = 4096.0 / q;
    fogt = (z - start) / span;
    fogt = FClamp(fogt, 0.0, 1.0);
    hgl_fog_lut[q] = ToI64(fogt * 255.0);
  }
  hgl_fog_lut[0] = 255;
  HGLClearZ;
}

// Per-frame fog color (O(1); amounts were built once in HGLInit).
U0 HGLSetFog(U32 col)
{
  hgl_fog_col = col;
}

// Rasterize one convex polygon (3..5 vertices) given per-vertex eye-space
// coordinates.  UVs and all texturing state come from the hgl_* globals:
// TempleOS HolyC only passes the first few arguments reliably, so this
// call deliberately takes exactly four.
U0 HGLRaster(I64 nv, F64 *ex, F64 *ey, F64 *ez)
{
  F64 sx[5], sy[5], A[5], B[5], W[5];
  F64 edy[5], esx[5], eA[5], eB[5], eW[5];
  I64 kn[5];
  F64 t, ya, yb, xa, xb, xl, xr, Al, Ar, Bl, Br, Wl, Wr, xspan, t0;
  I64 i, j, k, y, y0, y1, x, x0, x1, srow, zrow, ti;
  I64 tul, tur, tvl, tvr, twl, twr, tu, tv, ww, du, dv, dw;
  I64 izq, inv, upx, upy, tx, ty, fb, a;
  I64 fmr, fmg, fmb;
  U32 ccol;
  F64 miny, maxy, minsx, maxsx;
  if (nv < 3) return;
  miny = 1e30;
  maxy = -1e30;
  minsx = 1e30;
  maxsx = -1e30;
  for (i = 0; i < nv; i++) {
    // NaN-safe guard: NaN fails both >= and <=, negatives and near-zero
    // eye depths are garbage that caused wild jumps through the
    // reciprocal table before this existed.
    if (!(ez[i] >= 0.05)) return;
    sx[i] = hgl_w * 0.5 + ex[i] * hgl_focal / ez[i];
    sy[i] = hgl_h * 0.5 - ey[i] * hgl_focal / ez[i];
    W[i]  = 4096.0 / ez[i];
    A[i]  = hgl_cur_uu[i] * W[i];       // u * 4096 / z
    B[i]  = hgl_cur_vv[i] * W[i];       // v * 4096 / z
    if (sy[i] < miny) miny = sy[i];
    if (sy[i] > maxy) maxy = sy[i];
    if (sx[i] < minsx) minsx = sx[i];
    if (sx[i] > maxsx) maxsx = sx[i];
  }
  y0 = IClamp(ToI64(Ceil(miny)), 0, hgl_h - 1);
  y1 = IClamp(ToI64(Floor(maxy)), 0, hgl_h - 1);
  // Per-edge setup: one reciprocal per edge instead of one divide per
  // scanline crossing, and precomputed next-vertex indices (the old
  // per-scanline % was a divide too).
  for (j = 0; j < nv; j++) {
    k = j + 1;
    if (k == nv) k = 0;
    kn[j] = k;
    ya = sy[j];
    yb = sy[k];
    if (ya == yb) {
      edy[j] = 0;                        // horizontal edge never crosses
    } else {
      edy[j] = 1.0 / (yb - ya);
      esx[j] = (sx[k] - sx[j]) * edy[j];
      eA[j]  = (A[k] - A[j]) * edy[j];
      eB[j]  = (B[k] - B[j]) * edy[j];
      eW[j]  = (W[k] - W[j]) * edy[j];
    }
  }
  // Far or grazing faces minify the texture heavily; point sampling
  // them turns into noise, so switch to the 8x8 box-filtered mip bank
  // (the software stand-in for MC's mipmaps).  Threshold: projected
  // face area in pixels; below it a texel is under ~1.4px on screen.
  if (hgl_atlas_p && hgl_mip_p &&
      (maxsx - minsx) * (maxy - miny) < 512.0) {
    hgl_atlas_p = hgl_mip_p;
    hgl_atlas_stride = 8;
    hgl_shift = 9;
  }
  for (y = y0; y <= y1; y++) {
    xl = 1e30;  xr = -1e30;
    Al = 0;  Bl = 0;  Wl = 1;
    Ar = 0;  Br = 0;  Wr = 1;
    for (j = 0; j < nv; j++) {
      ya = sy[j];
      yb = sy[kn[j]];
      if (edy[j] != 0 && ((y >= ya && y < yb) || (y >= yb && y < ya))) {
        t = y - ya;                    // delta form: slopes carry edy
        xa = sx[j] + esx[j] * t;
        if (xa < xl) {
          xl = xa;
          Al = A[j] + eA[j] * t;
          Bl = B[j] + eB[j] * t;
          Wl = W[j] + eW[j] * t;
        }
        if (xa > xr) {
          xr = xa;
          Ar = A[j] + eA[j] * t;
          Br = B[j] + eB[j] * t;
          Wr = W[j] + eW[j] * t;
        }
      }
    }
    if (xr >= xl) {
      x0 = IClamp(ToI64(Ceil(xl)), 0, hgl_w - 1);
      x1 = IClamp(ToI64(Floor(xr)), 0, hgl_w - 1);
      if (x1 >= x0) {
        srow = y * hgl_stride;
        zrow = y * hgl_w;
        if (xr > xl) {
          xspan = xr - xl;
          Wl = IClamp(Wl, 1, 65536);
          Wr = IClamp(Wr, 1, 65536);
          t0 = (x0 - xl) / xspan;
          du = ToI64((Ar - Al) * 65536.0 / xspan);
          dv = ToI64((Br - Bl) * 65536.0 / xspan);
          dw = ToI64((Wr - Wl) * 65536.0 / xspan);
          tu = ToI64((Al + (Ar - Al) * t0) * 65536.0);
          tv = ToI64((Bl + (Br - Bl) * t0) * 65536.0);
          ww = ToI64((Wl + (Wr - Wl) * t0) * 65536.0);
        } else {
          Wl = IClamp(Wl, 1, 65536);
          du = 0;  dv = 0;  dw = 0;
          tu = Al * 65536;
          tv = Bl * 65536;
          ww = Wl * 65536;
        }
        for (x = x0; x <= x1; x++) {
          izq = ww >> 16;
          if (izq > hgl_z[zrow + x]) {
            inv = hgl_inv[izq];
            upx = (tu * inv) >> 46;
            upy = (tv * inv) >> 46;
            // Clamp to the tile: fixed-point overshoot at face edges
            // must wrap to the SAME texel, not to the opposite side of
            // the tile (masking made rim texels drip down dirt faces).
            tx = upx >> hgl_shift;
            if (tx >= hgl_atlas_stride) tx = hgl_atlas_stride - 1;
            ty = upy >> hgl_shift;
            if (ty >= hgl_atlas_stride) ty = hgl_atlas_stride - 1;
            if (hgl_atlas_p) {
              ccol = hgl_atlas_p[ty * hgl_atlas_stride + tx];
              a = (ccol >> 24) & 255;
            } else {
              ccol = hgl_ramp[hgl_texels[(ty << 4) + tx]];
              a = hgl_alpha;
            }
            if (a > 0) {                // alpha test: atlas holes skip z
              hgl_z[zrow + x] = izq;
              if (hgl_fogt > 0) {
                fb = hgl_fog_lut[izq];
                if (fb > 0) {
                  // inline fog blend: inputs are bounded (fb 0..255,
                  // channels 0..255) so no clamping is needed and we
                  // avoid a GpuMix call per pixel
                  fmr = (((ccol >> 16) & 255) * (256 - fb)
                      + ((hgl_fog_col >> 16) & 255) * fb) >> 8;
                  fmg = (((ccol >> 8) & 255) * (256 - fb)
                      + ((hgl_fog_col >> 8) & 255) * fb) >> 8;
                  fmb = ((ccol & 255) * (256 - fb)
                      + (hgl_fog_col & 255) * fb) >> 8;
                  ccol = (fmr << 16) | (fmg << 8) | fmb;
                }
              }
              if (a == 255) hgl_fb[srow + x] = ccol;
              else hgl_fb[srow + x] = GpuMix(hgl_fb[srow + x], ccol, a);
            }
          }
          tu += du;  tv += dv;  ww += dw;
        }
      }
    }
  }
}

#ifndef HGL_HOST

// Load the true-color atlas embedded by the ISO patcher
// (::/Downloads/ATLAS.BIN, one full-bright copy) and build the 16
// light-level copies in memory: level 15 is the file, levels 0..14 are
// GpuScale-darkened versions with the alpha byte preserved.
U0 HGLLoadAtlas()
{
  I64 sz = 0, l, k, pct, t, mx, my, x, y, r, g, b, a;
  U8 *raw;
  U32 p, q2, *src, *dst;
  if (!FileFind("::/Downloads/ATLAS.BIN")) {
    hgl_atlas = 0;
    return;
  }
  raw = FileRead("::/Downloads/ATLAS.BIN", &sz);
  if (!raw || sz < 65536) {
    hgl_atlas = 0;
    return;
  }
  hgl_atlas = MAlloc(65536 * 16);
  MemCpy(hgl_atlas + 16384 * 15, raw, 65536);
  Free(raw);
  for (l = 0; l < 15; l++) {
    pct = ToI64((l + 1) * 100.0 / 16.0);
    for (k = 0; k < 16384; k++) {
      p = hgl_atlas[16384 * 15 + k];
      hgl_atlas[16384 * l + k] = GpuScale(p & 0xFFFFFF, pct) | (p & 0xFF000000);
    }
  }
  // Build a 2x2 box-filtered 8x8 mip of every tile, per light copy, so
  // distant and grazing faces sample averaged texels instead of
  // point-sampled noise (the software stand-in for MC's mipmaps).
  // AFTER the light copies: the mips average the shaded texels.
  hgl_mip = MAlloc(16 * 48 * 64 * 4);
  for (l = 0; l < 16; l++)
    for (t = 0; t < 48; t++)
      for (my = 0; my < 8; my++)
        for (mx = 0; mx < 8; mx++) {
          src = hgl_atlas + l * 16384 + (t & 7) * 16 + (t >> 3) * 128 * 16;
          dst = hgl_mip + l * 3072 + t * 64;
          r = 0;  g = 0;  b = 0;  a = 0;
          for (y = 0; y < 2; y++)
            for (x = 0; x < 2; x++) {
              q2 = src[(my * 2 + y) * 128 + mx * 2 + x];
              r += (q2 >> 16) & 255;
              g += (q2 >> 8) & 255;
              b += q2 & 255;
              a += (q2 >> 24) & 255;
            }
          dst[my * 8 + mx] = (((r + 2) >> 2) << 16) | (((g + 2) >> 2) << 8)
                           | ((b + 2) >> 2) | (((a + 2) >> 2) << 24);
        }
}

// Game glue: draw renderer face fi from the face arrays.  Embedded by
// make_gpu_source.py into the GPU build, after the face globals exist.
// With an atlas loaded the face samples true-color texels from the light
// copy matching its direction shading and the current day light;
// otherwise it falls back to the classic 16-entry shade-ramp tiles.
U0 HGLFace(I64 fi)
{
  I64 nv, i, lightidx, k;
  F64 ex[5], ey[5], ez[5], shade[6];
  I64 uu[5], vv[5];                      // UVs are 4096-fixed I64s; F64
  nv = hgl_nv[fi];                       // locals here bit-mangled them
  for (i = 0; i < nv; i++) {
    ex[i] = hgl_ex[fi * 5 + i];
    ey[i] = hgl_ey[fi * 5 + i];
    ez[i] = hgl_ez[fi * 5 + i];
    uu[i] = hgl_uu[fi * 5 + i];
    vv[i] = hgl_vv[fi * 5 + i];
    // Game-range guard on eye depth: the renderer never emits faces
    // beyond the fog distance, so anything outside this is a garbage
    // record (the historical wild-jump crash).
    if (ez[i] < 0.05 || ez[i] > 64.0) return;
  }
  hgl_ramp = face_cols + fi * 16;
  hgl_fogt = ffogT[fi];
  hgl_cur_uu = uu;
  hgl_cur_vv = vv;
  if (hgl_atlas) {
    // Minecraft's classic directional shading (top 1.0, bottom 0.5,
    // +-Z 0.8, +-X 0.6) times the day-night dim curve shared with the
    // painter path (keep 0.35/0.65 in sync with EmitFace's lightpct).
    shade[D_POSX] = 0.6;  shade[D_NEGX] = 0.6;
    shade[D_POSY] = 1.0;  shade[D_NEGY] = 0.5;
    shade[D_POSZ] = 0.8;  shade[D_NEGZ] = 0.8;
    lightidx = ToI64(15.0 * (0.35 + 0.65 * day_light) * shade[fdir[fi]]
                     + 0.5);
    lightidx = IClamp(lightidx, 0, 15);
    k = hgl_texb[fi];                  // tile index
    hgl_atlas_p = hgl_atlas + lightidx * 16384
                + (k & 7) * 16 + (k >> 3) * ATLAS_W * 16;
    hgl_atlas_stride = ATLAS_W;
    hgl_shift = 8;
    hgl_mip_p = hgl_mip + lightidx * 3072 + k * 64;
    hgl_alpha = 255;
  } else {
    // No atlas: classic shade-ramp tiles.  hgl_texb holds atlas tile
    // origins, so recompute the gt_tex offset from the block and face.
    hgl_atlas_p = 0;
    hgl_atlas_stride = 16;
    hgl_shift = 8;
    hgl_texels = gt_tex + (fblk[fi] * 6 + fdir[fi]) * 256;
    hgl_alpha = falpha[fi];
  }
  HGLRaster(nv, ex, ey, ez);
}

#endif  // HGL_HOST
