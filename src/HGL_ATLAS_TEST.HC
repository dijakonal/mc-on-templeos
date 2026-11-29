// Host bench for the HolyGL atlas fetch path: renders a quad through
// HGLRaster sampling the REAL atlas.bin (grass-top tile, full-bright
// copy).  Expected output (hgl_atlas_check.png): a green noisy grass
// texture, perspective-scaled.  A flat color means the fetch is broken.
extern "c" I64 printf(I8 *fmt, ...);
extern "c" U0 *malloc(U64 n);
extern "c" U0 free(U0 *p);
extern "c" F64 ceil(F64 x);
extern "c" F64 floor(F64 x);
extern "c" U0 *fopen(I8 *path, I8 *mode);
extern "c" I64 fread(U0 *buf, I64 sz, I64 n, U0 *f);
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
#define HGL_HOST
#include "HGL.HC"

U8 atlas[65536];
U32 myfb[65536];
U8 tarr[256];
U32 ramp[16];

I64 main()
{
  I64 i;
  F64 ex[4], ey[4], ez[4];
  I64 uu[4], vv[4];
  U32 *ap;
  U0 *f;
  f = fopen("atlas.bin", "rb");
  if (!f) { printf("no atlas.bin\n"); return 1; }
  fread(atlas, 1, 65536, f);
  // sand tile 9 (k=9), full-bright file copy, origin = 16 + 2048
  ap = atlas;
  ap += 9 * 16 + (9 >> 3) * 128 * 16;
  HGLInit(myfb, 256, 256, 256, 4.0, 4.5);
  for (i = 0; i < 65536; i++) hgl_fb[i] = GpuRgb(30, 40, 60);
  HGLSetFog(GpuRgb(169, 214, 242));
  HGLSetProjection(300.0);
  ex[0] = -1.2; ey[0] = -0.6; ez[0] = 3.0;
  ex[1] =  1.2; ey[1] = -0.6; ez[1] = 3.0;
  ex[2] =  1.2; ey[2] =  0.6; ez[2] = 4.0;
  ex[3] = -1.2; ey[3] =  0.6; ez[3] = 4.0;
  uu[0] = 0;    vv[0] = 0;
  uu[1] = 4096; vv[1] = 0;
  uu[2] = 4096; vv[2] = 4096;
  uu[3] = 0;    vv[3] = 4096;
  hgl_ramp = ramp;  hgl_texels = tarr;
  hgl_atlas_p = ap; hgl_atlas_stride = 128;
  hgl_alpha = 255;  hgl_fogt = 0;
  hgl_cur_uu = uu;  hgl_cur_vv = vv;
  HGLRaster(4, ex, ey, ez);
  printf("P6\n256 256\n255\n");
  for (i = 0; i < 256 * 256; i++)
    printf("%c%c%c", (hgl_fb[i] >> 16) & 255, (hgl_fb[i] >> 8) & 255, hgl_fb[i] & 255);
  return 0;
}
