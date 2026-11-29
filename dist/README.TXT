HolyCraft distribution CD
=========================

This CD installs the HolyCraft game (a Minecraft-style voxel sandbox
written in HolyC) onto a TempleOS machine.

Automatic install
-----------------
Boot this CD on the TempleOS machine (with the installed system's disk
attached).  The installer runs at boot, copies the game to the first
writable drive it finds and registers it in that drive's Once.HC.
Reboot: the game starts automatically.

Manual install
--------------
At a terminal, include the installer from the CD drive letter:

  #include "D:/HOLYCRAFT/Install.HC"

Contents
--------
  /HOLYCRAFT/Install.HC    this installer
  /HOLYCRAFT/MCRAFT.HC     the game (self-contained source, compiles at boot)
  /HOLYCRAFT/ATLAS.BIN     the texture atlas
  /HOLYCRAFT/JVM.HC        HolyJVM: a Java bytecode interpreter (experimental)
  /HOLYCRAFT/README.TXT    this file

Notes
-----
* The game renders through a VBE linear framebuffer driver that
  programs Bochs/QEMU VBE registers; under QEMU use -vga std.  On real
  hardware the same code path requires a VBE linear framebuffer.
* The game reads its texture atlas from ::/Downloads/ATLAS.BIN on the
  drive it boots from.
* HolyJVM is the foundation for running real Minecraft Java bytecode
  on TempleOS; it is shipped here as an experimental extra.
