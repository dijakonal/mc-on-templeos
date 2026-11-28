// Minimal host shims so HGL.HC compiles and runs under hcc on Linux.
extern "c" I64 printf(I8 *fmt, ...);
extern "c" U0 *malloc(U64 n);
extern "c" U0 free(U0 *p);
extern "c" F64 ceil(F64 x);
extern "c" F64 floor(F64 x);
I64 ToI64(F64 x) { return x(I64); }
F64 FClamp(F64 v, F64 a, F64 b) { if (v < a) v = a; if (v > b) v = b; return v; }
I64 IClamp(I64 v, I64 a, I64 b) { if (v < a) v = a; if (v > b) v = b; return v; }
F64 Ceil(F64 x) { return ceil(x); }
F64 Floor(F64 x) { return floor(x); }
U32 GpuRgb(I64 r, I64 g, I64 b) { return (r << 16) | (g << 8) | b; }
U32 GpuMix(U32 a, U32 b, I64 t) {
  I64 ar, ag, ab, br, bg, bb;
  t = IClamp(t, 0, 256);
  ar = (a >> 16) & 255;  ag = (a >> 8) & 255;  ab = a & 255;
  br = (b >> 16) & 255;  bg = (b >> 8) & 255;  bb = b & 255;
  return GpuRgb((ar * (256 - t) + br * t) >> 8,
                (ag * (256 - t) + bg * t) >> 8,
                (ab * (256 - t) + bb * t) >> 8);
}
U0 *MAlloc(U64 n) { return malloc(n); }
U0 Free(U0 *p) { free(p); }
// HolyGL — an OpenGL-style software 3D pipeline for TempleOS, in HolyC.
//
// Eye-space convex polygons in, perspective-correct textured pixels out.
// Features: z-buffer (free-order submission), per-pixel perspective-
// correct texture mapping through a fixed-point reciprocal table,
// per-pixel distance fog, alpha blending, backface-free submission.
// No hardware, no drivers: this is the softpipe of HolyC.
//
// Depth convention: the z-buffer stores 4096/eye_z (fixed point) —
// larger values are nearer.  The same quantity drives the perspective
// divide and the fog lookup, so one interpolation serves three jobs.

F64  hgl_focal;                        // projection focal length in pixels
I64  hgl_w, hgl_h, hgl_stride;
U32 *hgl_fb;                           // target framebuffer
I32 *hgl_z;                            // z-buffer, 4096/eye_z per pixel
U32  hgl_fog_col;                      // current fog color
U8  *hgl_fog_lut;                      // fog amount 0..255 by 4096/eye_z slot
U32 *hgl_inv;                          // 2^30 / w reciprocal table

U0 HGLInit(U32 *fb, I64 w, I64 h, I64 stride)
{
  I64 q;
  hgl_fb = fb;
  hgl_w = w;
  hgl_h = h;
  hgl_stride = stride;
  hgl_z = MAlloc(w * h * 4);
  hgl_fog_lut = MAlloc(65536);
  hgl_inv = MAlloc(65537 * 4);
  hgl_inv[0] = 0x40000000;
  for (q = 1; q <= 65536; q++) hgl_inv[q] = 0x40000000 / q;
  for (q = 0; q < w * h; q++) hgl_z[q] = 0;
}

U0 HGLSetProjection(F64 focal)
{
  hgl_focal = focal;
}

U0 HGLClearZ()
{
  I64 q, n;
  n = hgl_w * hgl_h;
  for (q = 0; q < n; q++) hgl_z[q] = 0;
}

// Rebuild the fog amount table.  Call once per frame: the fog COLOR may
// change with the light level, the amounts only depend on depth.
U0 HGLSetFog(U32 col, F64 start, F64 span)
{
  I64 q;
  F64 z, fogt;
  hgl_fog_col = col;
  for (q = 1; q < 65536; q++) {
    z = 4096.0 / q;
    fogt = (z - start) / span;
    fogt = FClamp(fogt, 0.0, 1.0);
    hgl_fog_lut[q] = ToI64(fogt * 255.0);
  }
  hgl_fog_lut[0] = 255;
}

// Rasterize one convex polygon (3..5 vertices) given per-vertex eye-space
// coordinates, per-vertex UVs (4096-fixed over the face), a 16-entry shade
// ramp, the tile's 256 texel shade indices, an alpha and a face fog amount.
U0 HGLRaster(I64 nv, F64 *ex, F64 *ey, F64 *ez, I64 *uu, I64 *vv,
             U32 *ramp, U8 *texels, I64 alpha, I64 fogt)
{
  F64 sx[5], sy[5], A[5], B[5], W[5];
  F64 t, ya, yb, xa, xb, xl, xr, Al, Ar, Bl, Br, Wl, Wr, xspan, t0;
  I64 i, j, k, y, y0, y1, x, x0, x1, srow, zrow, ti;
  I64 tul, tur, tvl, tvr, twl, twr, tu, tv, ww, du, dv, dw;
  I64 izq, inv, upx, upy, tx, ty, fb;
  U32 ccol;
  F64 miny, maxy;
  if (nv < 3) return;
  miny = 1e30;
  maxy = -1e30;
  for (i = 0; i < nv; i++) {
    if (ez[i] < 0.05) return;           // defensive: pre-clipped input
    sx[i] = hgl_w * 0.5 + ex[i] * hgl_focal / ez[i];
    sy[i] = hgl_h * 0.5 - ey[i] * hgl_focal / ez[i];
    W[i]  = 4096.0 / ez[i];
    A[i]  = uu[i] * W[i];               // u * 4096 / z
    B[i]  = vv[i] * W[i];               // v * 4096 / z
    if (sy[i] < miny) miny = sy[i];
    if (sy[i] > maxy) maxy = sy[i];
  }
  y0 = IClamp(ToI64(Ceil(miny)), 0, hgl_h - 1);
  y1 = IClamp(ToI64(Floor(maxy)), 0, hgl_h - 1);
  for (y = y0; y <= y1; y++) {
    xl = 1e30;  xr = -1e30;
    Al = 0;  Bl = 0;  Wl = 1;
    Ar = 0;  Br = 0;  Wr = 1;
    for (j = 0; j < nv; j++) {
      k = (j + 1) % nv;
      ya = sy[j];
      yb = sy[k];
      if (ya != yb && ((y >= ya && y < yb) || (y >= yb && y < ya))) {
        t = (y - ya) / (yb - ya);
        xa = sx[j] + (sx[k] - sx[j]) * t;
        if (xa < xl) {
          xl = xa;
          Al = A[j] + (A[k] - A[j]) * t;
          Bl = B[j] + (B[k] - B[j]) * t;
          Wl = W[j] + (W[k] - W[j]) * t;
        }
        if (xa > xr) {
          xr = xa;
          Ar = A[j] + (A[k] - A[j]) * t;
          Br = B[j] + (B[k] - B[j]) * t;
          Wr = W[j] + (W[k] - W[j]) * t;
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
            hgl_z[zrow + x] = izq;
            inv = hgl_inv[izq];
            upx = (tu * inv) >> 46;
            upy = (tv * inv) >> 46;
            tx = (upx >> 8) & 15;
            ty = (upy >> 8) & 15;
            ccol = ramp[(upx >> 8) & 15];   // BISECT: U-gradient instead of texels
            if (fogt > 0) {
              fb = hgl_fog_lut[izq];
              if (fb > 0) ccol = GpuMix(ccol, hgl_fog_col, fb);
            }
            if (alpha == 255) hgl_fb[srow + x] = ccol;
            else hgl_fb[srow + x] = GpuMix(hgl_fb[srow + x], ccol, alpha);
          }
          tu += du;  tv += dv;  ww += dw;
        }
      }
    }
  }
}


// ---- checkerboard verification -------------------------------------------
// One tilted quad, full UVs, a two-tone checker tile, a green->brown ramp.
// Expected output (hgl_check.png): a perspective-correct checkerboard --
// cells shrink toward the far edge.  A flat or warped image = broken.
U32 myfb[65536];
U8 tarr[256];
U32 ramp[16];

I64 main()
{
  I64 i, j, k;
  F64 ex[4], ey[4], ez[4];
  I64 uu[4], vv[4];
  HGLInit(myfb, 256, 256, 256);
  for (i = 0; i < 65536; i++) hgl_fb[i] = GpuRgb(30, 40, 60);
  for (i = 0; i < 16; i++)
    for (j = 0; j < 16; j++)
      tarr[i * 16 + j] = ((i / 2 + j / 2) & 1) * 12 + ((i + j) & 1);
  for (k = 0; k < 16; k++) ramp[k] = GpuMix(GpuRgb(90, 200, 80), GpuRgb(120, 80, 40), k * 16);
  HGLSetFog(GpuRgb(169, 214, 242), 4.0, 4.5);
  HGLSetProjection(300.0);
  ex[0] = -80; ey[0] = -60; ez[0] = 300;
  ex[1] =  80; ey[1] = -60; ez[1] = 300;
  ex[2] =  80; ey[2] =  60; ez[2] = 400;
  ex[3] = -80; ey[3] =  60; ez[3] = 400;
  uu[0] = 0;    vv[0] = 0;
  uu[1] = 4096; vv[1] = 0;
  uu[2] = 4096; vv[2] = 4096;
  uu[3] = 0;    vv[3] = 4096;
  HGLRaster(4, ex, ey, ez, uu, vv, ramp, tarr, 255, 0);
  printf("P6\n256 256\n255\n");
  for (i = 0; i < 256 * 256; i++)
    printf("%c%c%c", (hgl_fb[i] >> 16) & 255, (hgl_fb[i] >> 8) & 255, hgl_fb[i] & 255);
  return 0;
}
