/* HolyCraft installer.
   Runs automatically when the HolyCraft distribution CD boots on a
   TempleOS machine, or manually with:
     #include "D:/HOLYCRAFT/Install.HC"
   It copies the game, the texture atlas and the HolyJVM to the first
   writable drive it finds, then registers the game in that drive's
   Once.HC so it starts on every boot.  Nothing is overwritten: if
   Once.HC already mentions HolyCraft the installer leaves it alone. */

#define INST_NFILES     4
U8 *inst_src[INST_NFILES] = {"HC-GAME.HC", "HC-ATLAS.BIN", "HC-JVM.HC", "HC-README.TXT"};
U8 *inst_dst[INST_NFILES] = {"MCRAFT.HC",  "ATLAS.BIN",    "JVM.HC",    "README.TXT"};

I64 InstProbeSrc()          // ':' means the boot drive itself ("::")
{
  I64 d;
  U8 buf[64];
  if (FileFind("::/Home/HC-INSTALL.HC")) return ':';
  for (d = 'B'; d <= 'P'; d++) {
    StrPrint(buf, "%c:/Home/HC-INSTALL.HC", d);
    try {
      if (FileFind(buf)) return d;
    } catch {
      Fs->catch_except = TRUE;      // unmounted letters just miss
    }
  }
  return 0;
}

I64 InstProbeTarget()
{
  I64 d;
  U8 buf[64];
  for (d = 'C'; d <= 'P'; d++) {
    StrPrint(buf, "%c:/HCINST.TMP", d);
    try {
      if (FileWrite(buf, "OK", 2) > 0) {
        Del(buf);
        return d;
      }
    } catch {
      Fs->catch_except = TRUE;      // read-only or unmounted: miss
    }
  }
  return 0;
}

U0 InstCopy(U8 *src, U8 *dst)
{
  U8 *raw;
  I64 sz = 0;
  raw = FileRead(src, &sz);
  if (!raw) {
    Print("  ! could not read %s\n", src);
    return;
  }
  FileWrite(dst, raw, sz);
  Free(raw);
  Print("  installed %s (%d bytes)\n", dst, sz);
}

U0 InstPatchOnce(U8 *drv)
{
  U8 buf[64], *raw, *nu;
  I64 sz = 0, i, have, tail;
  StrPrint(buf, "%c:/Once.HC", drv);
  raw = FileRead(buf, &sz);
  if (!raw) {
    sz = 0;
    raw = MAlloc(1);
    raw[0] = 0;
  }
  have = FALSE;
  for (i = 0; i <= sz - 4; i++)
    if (raw[i] == 'H' && raw[i + 1] == 'o' && raw[i + 2] == 'l'
        && raw[i + 3] == 'y') {
      have = TRUE;
      break;
    }
  if (have) {
    Print("  %s already has HolyCraft; leaving it alone\n", buf);
    Free(raw);
    return;
  }
  nu = MAlloc(sz + 128);
  MemCpy(nu, raw, sz);
  StrPrint(nu + sz,
    "\n// >>> HolyCraft installer\n#include \"::/MCRAFT.HC\";\n// <<< HolyCraft\n");
  tail = StrLen(nu);
  FileWrite(buf, nu, sz + tail);
  Free(nu);
  Free(raw);
  Print("  registered the game in %s\n", buf);
}

U0 InstMainW(U8 *_)
{
  // run the installer in its own task: the boot task must never touch
// the game source (a compiler fault there takes the whole boot down)
Spawn(&InstMainW, NULL, "HolyCraft Installer");
}

U0 InstMain()
{
  I64 src, tgt, i;
  U8 sbuf[64], dbuf[64];
  Print("HolyCraft installer\n===================\n");
  MountIDEAuto;
  src = InstProbeSrc();
  if (!src) {
    Print("no HolyCraft distribution CD found (probed B:..P:)\n");
    return;
  }
  if (src == ':') Print("distribution CD: the boot drive\n");
  else Print("distribution CD: %c:\n", src);
  tgt = InstProbeTarget();
  if (!tgt) {
    Print("no writable drive found; boot the installed disk with this\n");
    Print("CD attached and the installer will run again.\n");
    return;
  }
  if (src == tgt) {
    Print("source and target are the same drive; nothing to do\n");
    return;
  }
  Print("install target: %c:\n", tgt);
  for (i = 0; i < INST_NFILES; i++) {
    if (src == ':')
      StrPrint(sbuf, "::/Home/%s", inst_src[i]);
    else
      StrPrint(sbuf, "%c:/Home/%s", src, inst_src[i]);
    StrPrint(dbuf, "%c:/%s", tgt, inst_dst[i]);
    InstCopy(sbuf, dbuf);
  }
  if (src == ':')
    StrPrint(sbuf, "::/Home/HC-ATLAS.BIN");
  else
    StrPrint(sbuf, "%c:/Home/HC-ATLAS.BIN", src);
  StrPrint(dbuf, "%c:/Downloads/ATLAS.BIN", tgt);
  InstCopy(sbuf, dbuf);
  InstPatchOnce(tgt);
  Print("HolyCraft installed to %c:. Reboot to play.\n", tgt);
}

InstMain;
