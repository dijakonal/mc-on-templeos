// HolyJVM v0.2 — a Java bytecode interpreter for TempleOS.
//
// v0.2 scope: multiple classes, objects with fields and virtual dispatch,
// strings and StringBuilder as interpreter natives, longs, tableswitch,
// lookupswitch, wide, checkcast/instanceof, an output capture buffer, and
// real Java library classes (java/util/ArrayList) that run as Java code.
// Still no floats/doubles, no exceptions, no verifier.

#define JVM_CLASSES     16
#define JVM_CP_MAX     768
#define JVM_M_MAX      128
#define JVM_SF_MAX      64
#define JVM_FRAMES      96
#define JVM_STACK    262144
#define JVM_STEPLIMIT  800000000

// heap object tags: a heap pointer's first slot identifies its kind
#define JVM_ARR_MAGIC   0x4A415252
#define JVM_OBJ_MAGIC   0x4A4F424A
#define JVM_SB_MAGIC    0x4A534220
#define JVM_PS_MAGIC    0x4A505354

U8  *kbuf;
I64  klen;
I64  kofs;                             // parse offset into kbuf

I64  cls_count;
U8  *cls_name[JVM_CLASSES];
U8  *cls_super_name[JVM_CLASSES];
I64  cls_super[JVM_CLASSES];                   // class idx or -1
I64  cls_cp_n[JVM_CLASSES];
I64  cls_cp_tag[JVM_CLASSES][JVM_CP_MAX];
U8  *cls_cp_str[JVM_CLASSES][JVM_CP_MAX];
I64  cls_cp_num[JVM_CLASSES][JVM_CP_MAX];
I64  cls_cp_a[JVM_CLASSES][JVM_CP_MAX];
I64  cls_cp_b[JVM_CLASSES][JVM_CP_MAX];
I64  cls_m_n[JVM_CLASSES];
I64  cls_m_name[JVM_CLASSES][JVM_M_MAX];
I64  cls_m_desc[JVM_CLASSES][JVM_M_MAX];
U8  *cls_m_code[JVM_CLASSES][JVM_M_MAX];
I64  cls_m_clen[JVM_CLASSES][JVM_M_MAX];
I64  cls_m_maxl[JVM_CLASSES][JVM_M_MAX];
I64  cls_sf_n[JVM_CLASSES];
U8  *cls_sf_name[JVM_CLASSES][JVM_SF_MAX];
I64  cls_sf_val[JVM_CLASSES][JVM_SF_MAX];
I64  cls_fld_n[JVM_CLASSES];                   // own instance fields
U8  *cls_fld_name[JVM_CLASSES][JVM_SF_MAX];
I64  cls_inh_done[JVM_CLASSES];
I64  cls_inh[JVM_CLASSES];                     // inherited field slots

// interpreter state
I64  ex_cc;                                    // current class (CP owner)
U8  *ex_code;
I64  ex_clen;
I64  ex_pc;
I64  ex_sp;
I64  ex_nloc;
I64 *ex_locals;
I64  ex_stack[JVM_STACK];
I64  csp;
U8  *c_code[JVM_FRAMES];
I64  c_clen[JVM_FRAMES];
I64  c_pc[JVM_FRAMES];
I64  c_sp[JVM_FRAMES];
I64  c_nloc[JVM_FRAMES];
I64 *c_loc[JVM_FRAMES];
I64  c_cc[JVM_FRAMES];
I64  jvm_steps;

// captured program output (also echoed to the terminal)
U8  jout[262144];
I64 jout_n;

U0 JOutCh(U8 c)
{
  if (jout_n < 262100) {
    jout[jout_n++] = c;
    jout[jout_n] = 0;
  }
}

U0 JOutStr(U8 *s)
{
  while (*s) {
    JOutCh(*s);
    s++;
  }
}

U0 JOutInt(I64 v)
{
  // no U8 local arrays: TempleOS's compiler mishandles them in calls
  if (v < 0) {
    JOutCh('-');
    v = -v;
  }
  if (v >= 10) JOutInt(v / 10);
  JOutCh('0' + v % 10);
}

#ifdef __HCC__
U0 DbgStrLn(U8 *s) { printf("%s\n", s); }
U0 DbgInt(I64 v) { JOutInt(v); printf("%d", v); }
U0 DbgErr1(U8 *s) { printf("HolyJVM: %s\n", s); }
#else
U0 DbgStrLn(U8 *s) { Print("%s\n", s); }
U0 DbgInt(I64 v) { JOutInt(v); }
U0 DbgErr1(U8 *s) { Print("HolyJVM: %s\n", s); }
#endif

I64 RdU1(I64 i) { return kbuf[kofs + i]; }
I64 RdU2(I64 i) { return (kbuf[kofs + i] << 8) | kbuf[kofs + i + 1]; }
I64 RdU4(I64 i)
{
  return (kbuf[kofs + i] << 24) | (kbuf[kofs + i + 1] << 16)
       | (kbuf[kofs + i + 2] << 8) | kbuf[kofs + i + 3];
}

// JVM ints are 32-bit: sign-extend after arithmetic.
I64 S32(I64 x) { return (x << 32) >> 32; }

U8 *CpUtf8(I64 c, I64 i)
{
  if (i >= 1 && i < cls_cp_n[c] && cls_cp_tag[c][i] == 1) return cls_cp_str[c][i];
  return "";
}

I64 ClsFind(U8 *name)
{
  I64 i;
  for (i = 0; i < cls_count; i++)
    if (StrCmp(cls_name[i], name) == 0) return i;
  return -1;
}

U0 ParseClass(I64 idx)
{
  I64 i, tag, len, n, mi, ai, di, alen, an2, al2, acnt2, k2, k3, codelen,
      acc2, namei, desci, cnt, thisi, supi;
  U8 *keep;
  i = 8;                                        // magic + version
  cls_cp_n[idx] = RdU2(i);
  i += 2;
  for (n = 1; n < cls_cp_n[idx]; n++) {
    tag = RdU1(i);
    i += 1;
    cls_cp_tag[idx][n] = tag;
    if (tag == 1) {                             // Utf8
      len = RdU2(i);
      i += 2;
      cls_cp_str[idx][n] = MAlloc(len + 1);
      for (mi = 0; mi < len; mi++)
        cls_cp_str[idx][n][mi] = kbuf[kofs + i + mi];
      cls_cp_str[idx][n][len] = 0;
      i += len;
    } else if (tag == 3) {                      // Integer
      cls_cp_num[idx][n] = RdU4(i);
      i += 4;
    } else if (tag == 4) {                      // Float (kept raw)
      cls_cp_num[idx][n] = RdU4(i);
      i += 4;
    } else if (tag == 5) {                      // Long (two CP slots)
      cls_cp_num[idx][n] = RdU4(i) << 32 | RdU4(i + 4);
      i += 8;
      n++;
    } else if (tag == 6) {                      // Double (two CP slots)
      cls_cp_num[idx][n] = RdU4(i) << 32 | RdU4(i + 4);
      i += 8;
      n++;
    } else if (tag == 7) {                      // Class
      cls_cp_a[idx][n] = RdU2(i);
      i += 2;
    } else if (tag == 8) {                      // String
      cls_cp_a[idx][n] = RdU2(i);
      i += 2;
    } else if (tag == 9 || tag == 10 || tag == 11) {  // field/method/iface
      cls_cp_a[idx][n] = RdU2(i);
      cls_cp_b[idx][n] = RdU2(i + 2);
      i += 4;
    } else if (tag == 12) {                     // NameAndType
      cls_cp_a[idx][n] = RdU2(i);
      cls_cp_b[idx][n] = RdU2(i + 2);
      i += 4;
    } else if (tag == 15) {                     // MethodHandle
      i += 3;
    } else if (tag == 16) {                     // MethodType
      i += 2;
    } else if (tag == 17 || tag == 18) {        // Dynamic / InvokeDynamic
      i += 4;
    } else {
      i += 2;
    }
  }
  i += 2;                                       // access flags
  thisi = RdU2(i);                              // this class
  i += 2;
  supi = RdU2(i);                               // super class
  i += 2;
  cls_name[idx] = CpUtf8(idx, cls_cp_a[idx][thisi]);
  cls_super_name[idx] = CpUtf8(idx, cls_cp_a[idx][supi]);
  cnt = RdU2(i);                                // interfaces
  i += 2 + cnt * 2;
  cnt = RdU2(i);                                // fields
  i += 2;
  cls_sf_n[idx] = 0;
  cls_fld_n[idx] = 0;
  for (n = 0; n < cnt; n++) {
    acc2 = RdU2(i);
    ai = RdU2(i + 2);
    di = RdU2(i + 4);
    i += 6;
    alen = RdU2(i);
    i += 2 + alen;
    if (acc2 & 0x0008 && cls_sf_n[idx] < JVM_SF_MAX) {   // static
      cls_sf_name[idx][cls_sf_n[idx]] = CpUtf8(idx, ai);
      cls_sf_val[idx][cls_sf_n[idx]] = 0;
      cls_sf_n[idx]++;
    } else if (cls_fld_n[idx] < JVM_SF_MAX) {            // instance field
      cls_fld_name[idx][cls_fld_n[idx]] = CpUtf8(idx, ai);
      cls_fld_n[idx]++;
    }
  }
  cnt = RdU2(i);                                // methods
  i += 2;
  cls_m_n[idx] = 0;
  for (n = 0; n < cnt && cls_m_n[idx] < JVM_M_MAX; n++) {
    acc2 = RdU2(i);
    namei = RdU2(i + 2);
    desci = RdU2(i + 4);
    i += 6;
    acnt2 = RdU2(i);
    i += 2;
    keep = 0;
    codelen = 0;
    for (k2 = 0; k2 < acnt2; k2++) {
      an2 = RdU2(i);
      al2 = RdU4(i + 2);
      i += 6;
      if (StrCmp(CpUtf8(idx, an2), "Code") == 0) {
        cls_m_maxl[idx][cls_m_n[idx]] = RdU2(i);
        codelen = RdU4(i + 4);
        keep = MAlloc(codelen);
        for (k3 = 0; k3 < codelen; k3++)
          keep[k3] = kbuf[kofs + i + 8 + k3];
      }
      i += al2;
    }
    if (keep) {
      cls_m_name[idx][cls_m_n[idx]] = namei;
      cls_m_desc[idx][cls_m_n[idx]] = desci;
      cls_m_code[idx][cls_m_n[idx]] = keep;
      cls_m_clen[idx][cls_m_n[idx]] = codelen;
      cls_m_n[idx]++;
    }
  }
}

// ---- class table post-processing ------------------------------------------
I64 ClsInh(I64 c)          // inherited field slots (memoized)
{
  if (cls_inh_done[c]) return cls_inh[c];
  cls_inh_done[c] = 1;
  cls_inh[c] = 0;
  if (cls_super[c] >= 0)
    cls_inh[c] = ClsInh(cls_super[c]) + cls_fld_n[cls_super[c]];
  return cls_inh[c];
}

U0 ParseAll()
{
  I64 i, n, len, cnt;
  U8 *base;
  cnt = RdU4(0);
  i = 4;
  cls_count = 0;
  for (n = 0; n < cnt; n++) {
    kofs = i;
    len = RdU4(0);
    kofs = i + 4;                 // the class bytes start after the length
    ParseClass(cls_count);
    i += 4 + len;
    cls_count++;
  }
  for (i = 0; i < cls_count; i++) {
    cls_super[i] = ClsFind(cls_super_name[i]);
    cls_inh_done[i] = 0;
    cls_inh[i] = 0;
  }
}

I64 FindMethodIn(I64 c, U8 *name, U8 *desc)
{
  I64 i;
  for (i = 0; i < cls_m_n[c]; i++)
    if (StrCmp(CpUtf8(c, cls_m_name[c][i]), name) == 0
        && StrCmp(CpUtf8(c, cls_m_desc[c][i]), desc) == 0) return i;
  return -1;
}

// returns (class << 16) | method idx, or -1
I64 FindMethodWalk(I64 c, U8 *name, U8 *desc)
{
  I64 r;
  while (c >= 0) {
    r = FindMethodIn(c, name, desc);
    if (r >= 0) return r | (c << 16);
    c = cls_super[c];
  }
  return -1;
}

I64 GetStaticC(I64 c, U8 *name)
{
  I64 i;
  for (i = 0; i < cls_sf_n[c]; i++)
    if (StrCmp(cls_sf_name[c][i], name) == 0) return cls_sf_val[c][i];
  return 0;
}

U0 PutStaticC(I64 c, U8 *name, I64 v)
{
  I64 i;
  for (i = 0; i < cls_sf_n[c]; i++)
    if (StrCmp(cls_sf_name[c][i], name) == 0) cls_sf_val[c][i] = v;
}

// number of argument slots a descriptor's parameter list occupies
I64 DescArgs(U8 *d)
{
  I64 i = 1, n = 0;
  while (d[i] != ')') {
    if (d[i] == 'L') {
      n++;
      while (d[i] != ';') i++;
    } else if (d[i] == '[') {
      n++;
      while (d[i] == '[') i++;
      if (d[i] == 'L')
        while (d[i] != ';') i++;
    } else {
      n++;
    }
    i++;
  }
  return n;
}

I64 NewArray(I64 len)
{
  I64 *a;
  if (len < 0) len = 0;
  a = MAlloc((len + 2) * 8);
  a[0] = JVM_ARR_MAGIC;
  a[1] = len;
  return a;
}

I64 NewObj(I64 c)
{
  I64 *o, total;
  ClsInh(c);
  total = 2 + cls_inh[c] + cls_fld_n[c];
  // native classes keep their state in the object block itself
  if (StrCmp(cls_name[c], "java/lang/StringBuilder") == 0) total = 6;
  o = MAlloc(total * 8);
  o[0] = JVM_OBJ_MAGIC;
  o[1] = c;
  return o;
}

I64 FieldSlot(I64 c, U8 *name)   // absolute slot for an instance field
{
  I64 i, r;
  ClsInh(c);
  for (i = 0; i < cls_fld_n[c]; i++)
    if (StrCmp(cls_fld_name[c][i], name) == 0)
      return 2 + cls_inh[c] + i;
  if (cls_super[c] >= 0) {
    r = FieldSlot(cls_super[c], name);
    if (r >= 0) return r;
  }
  return -1;
}

I64 RdC2(I64 i) { return (ex_code[i] << 8) | ex_code[i + 1]; }

I64 RdI4s(I64 i)   // signed 32-bit from the code stream
{
  I64 v = (ex_code[i] << 24) | (ex_code[i + 1] << 16)
        | (ex_code[i + 2] << 8) | ex_code[i + 3];
  if (v >= 2147483648) v -= 4294967296;
  return v;
}

// ---- natives ---------------------------------------------------------------
// The interpreter calls NativeCall for references to classes it implements
// natively (java/lang/String, StringBuilder, Math, System, PrintStream,
// Object).  Args are taken off ex_stack and results pushed back.

U8 *SBGrow(U8 *sb, I64 add)
{
  // sb layout: [SB_MAGIC, cap, len, data]; returns the new sb pointer
  I64 *s = sb, cap, len, need;
  U8 *nd;
  cap = s[1];
  len = s[2];
  need = len + add + 1;
  if (need > cap) {
    cap = need * 2;
    nd = MAlloc(cap);
    MemCpy(nd, s[3], len + 1);
    s = MAlloc(4 * 8);
    s[0] = JVM_SB_MAGIC;
    s[1] = cap;
    s[2] = len;
    s[3] = nd;
  }
  return s;
}

U0 SBApp(U8 *sb, U8 *txt)
{
  I64 *s = sb, len;
  U8 *tx = txt(U8 *);
  if (!tx) tx = "null";
  len = 0;
  while (tx[len]) len++;              // inline: don't trust the link order
  sb = SBGrow(sb, len);
  s = sb;
  MemCpy(s[3] + s[2], tx, len + 1);
  s[2] = s[2] + len;
}

U0 SBAppInt(U8 *sb, I64 v)
{
  U8 *tmp;
  I64 i = 23, neg;
  tmp = MAlloc(26);
  neg = 0;
  if (v < 0) neg = 1;
  tmp[i] = 0;
  if (v == 0) tmp[--i] = '0';
  while (v != 0) {
    if (neg) tmp[--i] = '0' - (v % 10);
    else tmp[--i] = '0' + (v % 10);
    v /= 10;
  }
  if (neg) tmp[--i] = '-';
  SBApp(sb, tmp + i);
  Free(tmp);
}

U0 PSWriteStr(U8 *s) { JOutStr(s); }
U0 PSWriteInt(I64 v) { JOutInt(v); }

U0 PSWriteObj(I64 o)
{
  I64 *op;
  if (o == 0) { PSWriteStr("null"); return; }
  op = o;
  if (op[0] == JVM_SB_MAGIC) { PSWriteStr(op[3]); return; }
  if (op[0] == JVM_ARR_MAGIC) { PSWriteStr("[array]"); return; }
  if (op[0] == JVM_OBJ_MAGIC) { PSWriteStr("[object]"); return; }
  PSWriteStr(o(U8 *));                // a HolyC string
}

U0 PSWriteVal(I64 v, U8 *desc, I64 argi)
{
  // desc: print arg #argi according to the method descriptor
  U8 t;
  t = desc[1 + argi];
  if (t == 'L' || t == '[') { PSWriteObj(v); return; }
  if (t == 'J') { PSWriteInt(v); return; }
  if (t == 'C') { JOutCh(v); return; }
  if (t == 'Z') { if (v) PSWriteStr("true"); else PSWriteStr("false"); return; }
  PSWriteInt(v);
}

// handles one native call.  returns TRUE if handled (stack updated).
I64 NativeCall(U8 *cn, U8 *mn, U8 *desc, I64 is_virtual)
{
  I64 argn, sp0, recv, a0, a1, i, r, k2, *op, abase;
  U8 *s0, *s1, *rs;
  argn = DescArgs(desc);
  sp0 = ex_sp - argn - is_virtual;      // the receiver (virtual) sits below
  abase = sp0 + is_virtual;             // the first explicit argument
  if (StrCmp(cn, "java/lang/String") == 0) {
    recv = 0;
    if (is_virtual) recv = ex_stack[sp0];
    rs = recv(U8 *);
    if (StrCmp(mn, "length") == 0) {
      ex_sp = sp0;
      ex_stack[ex_sp++] = StrLen(recv);
      return TRUE;
    }
    if (StrCmp(mn, "isEmpty") == 0) {
      ex_sp = sp0;
      ex_stack[ex_sp++] = StrLen(recv) == 0;
      return TRUE;
    }
    if (StrCmp(mn, "charAt") == 0) {
      a0 = ex_stack[abase];
      ex_sp = sp0;
      ex_stack[ex_sp++] = rs[a0];
      return TRUE;
    }
    if (StrCmp(mn, "equals") == 0) {
      a0 = ex_stack[abase];
      ex_sp = sp0;
      ex_stack[ex_sp++] = StrCmp(rs, a0(U8 *)) == 0;
      return TRUE;
    }
    if (StrCmp(mn, "hashCode") == 0) {
      ex_sp = sp0;
      r = 0;
      i = 0;
      while (rs[i]) { r = S32(r * 31 + rs[i]); i++; }
      ex_stack[ex_sp++] = r;
      return TRUE;
    }
    if (StrCmp(mn, "concat") == 0) {
      a0 = ex_stack[abase];
      ex_sp = sp0;
      s0 = MAlloc(StrLen(rs) + StrLen(a0(U8 *)) + 1);
      StrCpy(s0, rs);
      StrCat(s0, a0(U8 *));
      ex_stack[ex_sp++] = s0;
      return TRUE;
    }
    if (StrCmp(mn, "substring") == 0) {
      a0 = ex_stack[abase];
      a1 = StrLen(rs);
      if (argn == 2) a1 = ex_stack[abase + 1];
      ex_sp = sp0;
      s0 = MAlloc(a1 - a0 + 1);
      for (i = a0; i < a1; i++) s0[i - a0] = rs[i];
      s0[a1 - a0] = 0;
      ex_stack[ex_sp++] = s0;
      return TRUE;
    }
    if (StrCmp(mn, "indexOf") == 0) {
      a0 = ex_stack[abase];
      ex_sp = sp0;
      r = -1;
      i = 0;
      if (desc[2] == 'I') {              // indexOf(int ch)
        while (rs[i]) {
          if (rs[i] == a0) { r = i; break; }
          i++;
        }
      } else {                           // indexOf(String): prefix match
        s1 = a0(U8 *);
        while (rs[i]) {
          k2 = 0;
          while (s1[k2] && rs[i + k2] == s1[k2]) k2++;
          if (s1[k2] == 0) { r = i; break; }
          i++;
        }
      }
      ex_stack[ex_sp++] = r;
      return TRUE;
    }
    if (StrCmp(mn, "toString") == 0) {
      ex_sp = sp0;
      ex_stack[ex_sp++] = recv;
      return TRUE;
    }
  }
  if (StrCmp(cn, "java/lang/StringBuilder") == 0) {
    if (StrCmp(mn, "<init>") == 0) {
      // the receiver was allocated by `new` (an OBJ block): convert it
      op = ex_stack[sp0](I64 *);
      op[0] = JVM_SB_MAGIC;
      op[1] = 64;
      op[2] = 0;
      s1 = MAlloc(64)(U8 *);
      s1[0] = 0;
      op[3] = s1;
      if (argn == 1 && desc[1] == 'L') SBApp(ex_stack[sp0](U8 *), ex_stack[sp0 + 1](U8 *));
      if (argn == 1 && desc[1] == 'I') SBAppInt(ex_stack[sp0](U8 *), ex_stack[sp0 + 1]);
      ex_sp = sp0;
      return TRUE;
    }
    recv = ex_stack[sp0];                // the sb
    if (StrCmp(mn, "append") == 0) {
      a0 = ex_stack[abase];
      if (desc[1] == 'I') SBAppInt(recv, a0);
      else if (desc[1] == 'J') SBAppInt(recv, a0);
      else if (desc[1] == 'C') {
        op = recv(I64 *);
        s1 = op[3](U8 *);
        s1[op[2]] = a0;
        s1[op[2] + 1] = 0;
        op[2] = op[2] + 1;
      }
      else if (desc[1] == 'Z') {
        if (a0) SBApp(recv, "true");
        else SBApp(recv, "false");
      } else if (a0 == 0) SBApp(recv, "null");
      else SBApp(recv, a0(U8 *));
      ex_sp = sp0 + 1;
      ex_stack[ex_sp - 1] = recv;        // append returns this
      return TRUE;
    }
    if (StrCmp(mn, "toString") == 0) {
      op = recv;
      ex_sp = sp0;
      s0 = MAlloc(op[2] + 1);
      MemCpy(s0, op[3], op[2] + 1);
      ex_stack[ex_sp++] = s0;
      return TRUE;
    }
    if (StrCmp(mn, "length") == 0) {
      op = recv;
      ex_sp = sp0;
      ex_stack[ex_sp++] = op[2];
      return TRUE;
    }
  }
  if (StrCmp(cn, "java/lang/Math") == 0) {
    a0 = ex_stack[sp0 + argn - 1];
    a1 = ex_stack[sp0 + argn - 2];
    if (StrCmp(mn, "abs") == 0) {
      ex_sp = sp0;
      if (a0 < 0) a0 = -a0;
      ex_stack[ex_sp++] = a0;
      return TRUE;
    }
    if (StrCmp(mn, "max") == 0) {
      ex_sp = sp0;
      if (a1 > a0) a0 = a1;
      ex_stack[ex_sp++] = a0;
      return TRUE;
    }
    if (StrCmp(mn, "min") == 0) {
      ex_sp = sp0;
      if (a1 < a0) a0 = a1;
      ex_stack[ex_sp++] = a0;
      return TRUE;
    }
  }
  if (StrCmp(cn, "java/lang/System") == 0) {
    if (StrCmp(mn, "arraycopy") == 0) {
      // (src, srcPos, dst, dstPos, len)
      I64 *darr, *sarr;
      a0 = ex_stack[sp0 + 4];            // len
      r = ex_stack[sp0 + 3];             // dstPos
      darr = ex_stack[sp0 + 2](I64 *);   // dst
      a1 = ex_stack[sp0 + 1];            // srcPos
      sarr = ex_stack[sp0](I64 *);       // src
      ex_sp = sp0;
      for (k2 = 0; k2 < a0; k2++)
        darr[r + k2] = sarr[a1 + k2];
      return TRUE;
    }
    if (StrCmp(mn, "currentTimeMillis") == 0 || StrCmp(mn, "nanoTime") == 0) {
      ex_sp = sp0;
      ex_stack[ex_sp++] = 0;
      return TRUE;
    }
  }
  if (StrCmp(cn, "java/lang/Object") == 0) {
    recv = ex_stack[sp0];
    if (StrCmp(mn, "hashCode") == 0) {
      ex_sp = sp0;
      ex_stack[ex_sp++] = recv & 0xFFFFF;
      return TRUE;
    }
    if (StrCmp(mn, "equals") == 0) {
      a0 = ex_stack[sp0 + 1];
      ex_sp = sp0;
      ex_stack[ex_sp++] = recv == a0;
      return TRUE;
    }
    if (StrCmp(mn, "toString") == 0) {
      ex_sp = sp0;
      ex_stack[ex_sp++] = "[object]";
      return TRUE;
    }
    if (StrCmp(mn, "<init>") == 0) {
      ex_sp = sp0;                       // drop the receiver
      return TRUE;
    }
  }
  return FALSE;
}

// PrintStream natives need the receiver to be the PS singleton; they are
// dispatched the same way but always succeed.
I64 NativePS(U8 *cn, U8 *mn, U8 *desc, I64 argn)
{
  I64 sp0, v, start;
  sp0 = ex_sp - argn - 1;               // the receiver sits below the args
  start = jout_n;
  if (StrCmp(mn, "println") == 0) {
    if (argn == 1 && desc[1] == 'L' && ex_stack[sp0 + 1] != 0) {
      PSWriteStr(ex_stack[sp0 + 1](U8 *));
    } else if (argn == 1) {
      v = ex_stack[sp0 + 1];
      PSWriteVal(v, desc, 0);
    }
    JOutCh(10);
    Print(jout + start, "");
    ex_sp = sp0;
    return TRUE;
  }
  if (StrCmp(mn, "print") == 0) {
    if (argn == 1 && desc[1] == 'L' && ex_stack[sp0 + 1] != 0) {
      PSWriteStr(ex_stack[sp0 + 1](U8 *));
    } else if (argn == 1) {
      v = ex_stack[sp0 + 1];
      PSWriteVal(v, desc, 0);
    }
    Print(jout + start, "");
    ex_sp = sp0;
    return TRUE;
  }
  return FALSE;
}

// ---- the interpreter -------------------------------------------------------
// Execute method (ccls, mi).  args are already on ex_stack.
I64 Exec(I64 ccls, I64 mi)
{
  I64 result, op, op2, idx, cval, v, v2, aref, aidx, argn, k, k2, tgt, n, i;
  I64 *aptr;
  U8 *cn, *mn, *desc;
  result = 0;
  csp = 0;
  ex_cc = ccls;
  ex_code = cls_m_code[ccls][mi];
  ex_clen = cls_m_clen[ccls][mi];
  ex_pc = 0;
  ex_sp = 0;
  ex_nloc = cls_m_maxl[ccls][mi];
  ex_locals = MAlloc(ex_nloc * 8 + 8);
  for (k = 0; k < ex_nloc; k++) ex_locals[k] = 0;
  jvm_steps = 0;
  while (TRUE) {
    jvm_steps++;
    if (jvm_steps > JVM_STEPLIMIT) {
      DbgErr1("step limit exceeded");
      return 0;
    }
    if (ex_pc < 0 || ex_pc >= ex_clen) {
      DbgErr1("pc out of range");
      return 0;
    }
    op = ex_code[ex_pc];
    if (op == 0x00) {                   // nop
      ex_pc++;
    } else if (op == 0x01) {            // aconst_null
      ex_stack[ex_sp++] = 0;
      ex_pc++;
    } else if (op >= 0x02 && op <= 0x08) {   // iconst_m1..iconst_5
      ex_stack[ex_sp++] = op - 0x03;
      ex_pc++;
    } else if (op == 0x09 || op == 0x0a) {   // lconst_0/1
      ex_stack[ex_sp++] = op - 0x09;
      ex_pc++;
    } else if (op == 0x10) {            // bipush
      cval = ex_code[ex_pc + 1];
      if (cval >= 128) cval -= 256;
      ex_stack[ex_sp++] = cval;
      ex_pc += 2;
    } else if (op == 0x11) {            // sipush
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      ex_stack[ex_sp++] = cval;
      ex_pc += 3;
    } else if (op == 0x12) {            // ldc
      idx = ex_code[ex_pc + 1];
      if (cls_cp_tag[ex_cc][idx] == 3) ex_stack[ex_sp++] = cls_cp_num[ex_cc][idx];
      else if (cls_cp_tag[ex_cc][idx] == 5) ex_stack[ex_sp++] = cls_cp_num[ex_cc][idx];
      else if (cls_cp_tag[ex_cc][idx] == 8) ex_stack[ex_sp++] = CpUtf8(ex_cc, cls_cp_a[ex_cc][idx]);
      else ex_stack[ex_sp++] = 0;
      ex_pc += 2;
    } else if (op == 0x13 || op == 0x14) {   // ldc_w / ldc2_w
      idx = RdC2(ex_pc + 1);
      if (cls_cp_tag[ex_cc][idx] == 3 || cls_cp_tag[ex_cc][idx] == 5)
        ex_stack[ex_sp++] = cls_cp_num[ex_cc][idx];
      else if (cls_cp_tag[ex_cc][idx] == 8)
        ex_stack[ex_sp++] = CpUtf8(ex_cc, cls_cp_a[ex_cc][idx]);
      else ex_stack[ex_sp++] = 0;
      ex_pc += 3;
    } else if (op == 0x15 || op == 0x19) {   // iload / aload
      ex_stack[ex_sp++] = ex_locals[ex_code[ex_pc + 1]];
      ex_pc += 2;
    } else if (op == 0x16 || op == 0x18) {   // lload / dload
      ex_stack[ex_sp++] = ex_locals[ex_code[ex_pc + 1]];
      ex_pc += 2;
    } else if (op >= 0x1a && op <= 0x1d) {   // iload_0..3
      ex_stack[ex_sp++] = ex_locals[op - 0x1a];
      ex_pc++;
    } else if (op >= 0x1e && op <= 0x21) {   // lload_0..3
      ex_stack[ex_sp++] = ex_locals[op - 0x1e];
      ex_pc++;
    } else if (op >= 0x2a && op <= 0x2d) {   // aload_0..3
      ex_stack[ex_sp++] = ex_locals[op - 0x2a];
      ex_pc++;
    } else if (op == 0x2e || op == 0x33 || op == 0x35) {  // iaload/baload/laload
      aidx = ex_stack[ex_sp - 1];
      aref = ex_stack[ex_sp - 2];
      ex_sp -= 2;
      aptr = aref;
      if (aidx < 0 || aidx >= aptr[1]) {
        DbgErr1("array index out of range");
        return 0;
      }
      ex_stack[ex_sp++] = aptr[2 + aidx];
      ex_pc++;
    } else if (op == 0x32) {            // aaload
      aidx = ex_stack[ex_sp - 1];
      aref = ex_stack[ex_sp - 2];
      ex_sp -= 2;
      aptr = aref;
      if (aidx < 0 || aidx >= aptr[1]) {
        DbgErr1("array index out of range");
        return 0;
      }
      ex_stack[ex_sp++] = aptr[2 + aidx];
      ex_pc++;
    } else if (op == 0x36 || op == 0x3a) {   // istore / astore
      ex_locals[ex_code[ex_pc + 1]] = ex_stack[--ex_sp];
      ex_pc += 2;
    } else if (op == 0x37 || op == 0x39) {   // lstore / dstore
      ex_locals[ex_code[ex_pc + 1]] = ex_stack[--ex_sp];
      ex_pc += 2;
    } else if (op >= 0x3b && op <= 0x3e) {   // istore_0..3
      ex_locals[op - 0x3b] = ex_stack[--ex_sp];
      ex_pc++;
    } else if (op >= 0x3f && op <= 0x42) {   // lstore_0..3
      ex_locals[op - 0x3f] = ex_stack[--ex_sp];
      ex_pc++;
    } else if (op >= 0x4b && op <= 0x4e) {   // astore_0..3
      ex_locals[op - 0x4b] = ex_stack[--ex_sp];
      ex_pc++;
    } else if (op >= 0x4f && op <= 0x56) {   // iastore/bastore/castore/sastore
      v = ex_stack[ex_sp - 1];
      aidx = ex_stack[ex_sp - 2];
      aref = ex_stack[ex_sp - 3];
      ex_sp -= 3;
      aptr = aref;
      if (aidx < 0 || aidx >= aptr[1]) {
        DbgErr1("array index out of range");
        return 0;
      }
      aptr[2 + aidx] = v;
      ex_pc++;
    } else if (op == 0x57) {            // pop
      ex_sp--;
      ex_pc++;
    } else if (op == 0x58) {            // pop2
      ex_sp -= 2;
      ex_pc++;
    } else if (op == 0x59) {            // dup
      ex_stack[ex_sp] = ex_stack[ex_sp - 1];
      ex_sp++;
      ex_pc++;
    } else if (op == 0x5a) {            // dup_x1
      v = ex_stack[ex_sp - 1];
      ex_stack[ex_sp - 1] = ex_stack[ex_sp - 2];
      ex_stack[ex_sp - 2] = v;
      ex_pc++;
    } else if (op == 0x5c) {            // dup2
      ex_stack[ex_sp] = ex_stack[ex_sp - 2];
      ex_stack[ex_sp + 1] = ex_stack[ex_sp - 1];
      ex_sp += 2;
      ex_pc++;
    } else if (op == 0x60) {            // iadd
      v = S32(ex_stack[ex_sp - 2] + ex_stack[ex_sp - 1]);
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x61) {            // ladd
      v = ex_stack[ex_sp - 2] + ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x64) {            // isub
      v = S32(ex_stack[ex_sp - 2] - ex_stack[ex_sp - 1]);
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x65) {            // lsub
      v = ex_stack[ex_sp - 2] - ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x68) {            // imul
      v = S32(ex_stack[ex_sp - 2] * ex_stack[ex_sp - 1]);
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x69) {            // lmul
      v = ex_stack[ex_sp - 2] * ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x6c || op == 0x6e) {   // idiv / irem
      v = ex_stack[ex_sp - 1];
      v2 = ex_stack[ex_sp - 2];
      ex_sp -= 2;
      if (v == 0) { DbgErr1("division by zero"); return 0; }
      if (op == 0x6c) v = S32(v2 / v);
      else v = S32(v2 % v);
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x6d || op == 0x6f) {   // ldiv / lrem
      v = ex_stack[ex_sp - 1];
      v2 = ex_stack[ex_sp - 2];
      ex_sp -= 2;
      if (v == 0) { DbgErr1("division by zero"); return 0; }
      if (op == 0x6d) v = v2 / v;
      else v = v2 % v;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x70) {            // ineg
      ex_stack[ex_sp - 1] = S32(-ex_stack[ex_sp - 1]);
      ex_pc++;
    } else if (op == 0x71) {            // lneg
      ex_stack[ex_sp - 1] = -ex_stack[ex_sp - 1];
      ex_pc++;
    } else if (op == 0x74) {            // i2l
      ex_pc++;
    } else if (op == 0x78) {            // ishl
      v = ex_stack[ex_sp - 2] << (ex_stack[ex_sp - 1] & 31);
      ex_sp -= 2;
      ex_stack[ex_sp++] = S32(v);
      ex_pc++;
    } else if (op == 0x79) {            // lshl
      v = ex_stack[ex_sp - 2] << (ex_stack[ex_sp - 1] & 63);
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x7a) {            // ishr
      v = ex_stack[ex_sp - 2] >> (ex_stack[ex_sp - 1] & 31);
      ex_sp -= 2;
      ex_stack[ex_sp++] = S32(v);
      ex_pc++;
    } else if (op == 0x7b) {            // lshr
      v = ex_stack[ex_sp - 2] >> (ex_stack[ex_sp - 1] & 63);
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x7c) {            // iushr
      v = (ex_stack[ex_sp - 2] & 0xFFFFFFFF) >> (ex_stack[ex_sp - 1] & 31);
      ex_sp -= 2;
      ex_stack[ex_sp++] = S32(v);
      ex_pc++;
    } else if (op == 0x7d) {            // lushr
      v = ex_stack[ex_sp - 2] >> (ex_stack[ex_sp - 1] & 63);
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x7e) {            // iand
      v = ex_stack[ex_sp - 2] & ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = S32(v);
      ex_pc++;
    } else if (op == 0x7f) {            // land
      v = ex_stack[ex_sp - 2] & ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x80) {            // ior
      v = ex_stack[ex_sp - 2] | ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = S32(v);
      ex_pc++;
    } else if (op == 0x81) {            // lor
      v = ex_stack[ex_sp - 2] | ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x82) {            // ixor
      v = ex_stack[ex_sp - 2] ^ ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = S32(v);
      ex_pc++;
    } else if (op == 0x83) {            // lxor
      v = ex_stack[ex_sp - 2] ^ ex_stack[ex_sp - 1];
      ex_sp -= 2;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x84) {            // iinc
      idx = ex_code[ex_pc + 1];
      cval = ex_code[ex_pc + 2];
      if (cval >= 128) cval -= 256;
      ex_locals[idx] = S32(ex_locals[idx] + cval);
      ex_pc += 3;
    } else if (op == 0x85) {            // l2i
      ex_stack[ex_sp - 1] = S32(ex_stack[ex_sp - 1]);
      ex_pc++;
    } else if (op == 0x88) {            // i2b
      ex_stack[ex_sp - 1] = (ex_stack[ex_sp - 1] << 56) >> 56;
      ex_pc++;
    } else if (op == 0x89) {            // i2c
      ex_stack[ex_sp - 1] = ex_stack[ex_sp - 1] & 0xFFFF;
      ex_pc++;
    } else if (op == 0x8a) {            // i2s
      ex_stack[ex_sp - 1] = (ex_stack[ex_sp - 1] << 48) >> 48;
      ex_pc++;
    } else if (op == 0x94) {            // lcmp
      v = ex_stack[ex_sp - 2];
      v2 = ex_stack[ex_sp - 1];
      ex_sp -= 2;
      if (v > v2) v = 1;
      else if (v < v2) v = -1;
      else v = 0;
      ex_stack[ex_sp++] = v;
      ex_pc++;
    } else if (op == 0x99) {            // ifeq
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v == 0) ex_pc += cval;
      else ex_pc += 3;
    } else if (op == 0x9a) {            // ifne
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v != 0) ex_pc += cval;
      else ex_pc += 3;
    } else if (op == 0x9b) {            // iflt
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v < 0) ex_pc += cval;
      else ex_pc += 3;
    } else if (op == 0x9c) {            // ifge
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v >= 0) ex_pc += cval;
      else ex_pc += 3;
    } else if (op == 0x9d) {            // ifgt
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v > 0) ex_pc += cval;
      else ex_pc += 3;
    } else if (op == 0x9e) {            // ifle
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v <= 0) ex_pc += cval;
      else ex_pc += 3;
    } else if (op >= 0x9f && op <= 0xa4) {   // if_icmpeq..le
      v2 = ex_stack[--ex_sp];
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      idx = 0;
      if (op == 0x9f && v == v2) idx = 1;
      if (op == 0xa0 && v != v2) idx = 1;
      if (op == 0xa1 && v < v2) idx = 1;
      if (op == 0xa2 && v >= v2) idx = 1;
      if (op == 0xa3 && v > v2) idx = 1;
      if (op == 0xa4 && v <= v2) idx = 1;
      if (idx) ex_pc += cval;
      else ex_pc += 3;
    } else if (op >= 0xa5 && op <= 0xa6) {   // if_acmpeq / if_acmpne
      v2 = ex_stack[--ex_sp];
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      idx = 0;
      if (op == 0xa5 && v == v2) idx = 1;
      if (op == 0xa6 && v != v2) idx = 1;
      if (idx) ex_pc += cval;
      else ex_pc += 3;
    } else if (op == 0xa7) {            // goto
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      ex_pc += cval;
    } else if (op == 0xa9) {            // ret (wide-only; jsr-less code ok)
      ex_pc = ex_locals[ex_code[ex_pc + 1]];
    } else if (op == 0xaa) {            // tableswitch
      i = ex_pc;
      i = (i + 4) & -4;                 // pad to 4
      v = ex_stack[--ex_sp];
      cval = RdI4s(i);
      idx = RdI4s(i + 4);
      k = RdI4s(i + 8);
      if (v >= idx && v <= k) ex_pc = i + 12 + (v - idx) * 4;
      else ex_pc = i + cval;
    } else if (op == 0xab) {            // lookupswitch
      i = ex_pc;
      i = (i + 4) & -4;
      v = ex_stack[--ex_sp];
      cval = RdI4s(i);
      n = RdI4s(i + 8);
      idx = 0;
      ex_pc = i + 12 + cval;
      for (k = 0; k < n; k++) {
        if (RdI4s(i + 12 + k * 8) == v) {
          ex_pc = i + 12 + k * 8 + RdI4s(i + 16 + k * 8);
          idx = 1;
        }
      }
    } else if (op == 0xac) {            // ireturn
      result = ex_stack[--ex_sp];
      Free(ex_locals);
      if (csp == 0) return result;
      csp--;
      ex_code = c_code[csp];
      ex_clen = c_clen[csp];
      ex_pc = c_pc[csp];
      ex_sp = c_sp[csp];
      ex_nloc = c_nloc[csp];
      ex_locals = c_loc[csp];
      ex_cc = c_cc[csp];
      ex_stack[ex_sp++] = result;
    } else if (op == 0xad || op == 0xb0) {   // lreturn / areturn
      result = ex_stack[--ex_sp];
      Free(ex_locals);
      if (csp == 0) return result;
      csp--;
      ex_code = c_code[csp];
      ex_clen = c_clen[csp];
      ex_pc = c_pc[csp];
      ex_sp = c_sp[csp];
      ex_nloc = c_nloc[csp];
      ex_locals = c_loc[csp];
      ex_cc = c_cc[csp];
      ex_stack[ex_sp++] = result;
    } else if (op == 0xb1) {            // return
      Free(ex_locals);
      if (csp == 0) return 0;
      csp--;
      ex_code = c_code[csp];
      ex_clen = c_clen[csp];
      ex_pc = c_pc[csp];
      ex_sp = c_sp[csp];
      ex_nloc = c_nloc[csp];
      ex_locals = c_loc[csp];
      ex_cc = c_cc[csp];
    } else if (op == 0xb2) {            // getstatic
      idx = RdC2(ex_pc + 1);
      cval = cls_cp_a[ex_cc][idx];      // class idx
      k = cls_cp_b[ex_cc][idx];         // NAT idx
      cn = CpUtf8(ex_cc, cls_cp_a[ex_cc][cval]);
      mn = CpUtf8(ex_cc, cls_cp_a[ex_cc][k]);
      v = 0;
      if (StrCmp(cn, "java/lang/System") == 0) {
        if (StrCmp(mn, "out") == 0) {
          // the PrintStream singleton
          aptr = MAlloc(2 * 8);
          aptr[0] = JVM_PS_MAGIC;
          aptr[1] = 1;
          v = aptr;
        }
      }
      if (v == 0) v = GetStaticC(ex_cc, mn);
      ex_stack[ex_sp++] = v;
      ex_pc += 3;
    } else if (op == 0xb3) {            // putstatic
      idx = RdC2(ex_pc + 1);
      v = ex_stack[--ex_sp];
      cval = cls_cp_a[ex_cc][idx];
      k = cls_cp_b[ex_cc][idx];
      PutStaticC(ex_cc, CpUtf8(ex_cc, cls_cp_a[ex_cc][k]), v);
      ex_pc += 3;
    } else if (op == 0xb4) {            // getfield
      idx = RdC2(ex_pc + 1);
      cval = cls_cp_b[ex_cc][idx];      // NAT idx
      aref = ex_stack[ex_sp - 1];
      aptr = aref;
      k = FieldSlot(aptr[1], CpUtf8(ex_cc, cls_cp_a[ex_cc][cval]));
      ex_stack[ex_sp - 1] = aptr[k];
      ex_pc += 3;
    } else if (op == 0xb5) {            // putfield
      idx = RdC2(ex_pc + 1);
      cval = cls_cp_b[ex_cc][idx];
      v = ex_stack[--ex_sp];
      aref = ex_stack[--ex_sp];
      aptr = aref;
      k = FieldSlot(aptr[1], CpUtf8(ex_cc, cls_cp_a[ex_cc][cval]));
      aptr[k] = v;
      ex_pc += 3;
    } else if (op == 0xb6 || op == 0xb7 || op == 0xb8) {  // invokevirtual/special/static
      idx = RdC2(ex_pc + 1);
      cval = cls_cp_a[ex_cc][idx];      // class idx
      k = cls_cp_b[ex_cc][idx];         // NAT idx
      cn = CpUtf8(ex_cc, cls_cp_a[ex_cc][cval]);
      mn = CpUtf8(ex_cc, cls_cp_a[ex_cc][k]);
      desc = CpUtf8(ex_cc, cls_cp_b[ex_cc][k]);
      argn = DescArgs(desc);
      // virtual/special calls carry the receiver below the args
      if (op != 0xb8 && NativePS(cn, mn, desc, argn)) { ex_pc += 3; continue; }
      if (op != 0xb8 && NativeCall(cn, mn, desc, 1)) { ex_pc += 3; continue; }
      if (op == 0xb8 && NativeCall(cn, mn, desc, 0)) { ex_pc += 3; continue; }
      // resolve the class
      tgt = ClsFind(cn);
      if (tgt < 0) {
        DbgErr1("class not found");
        return 0;
      }
      if (op == 0xb6) {                 // virtual: walk from the receiver
        aref = ex_stack[ex_sp - argn - 1];
        aptr = aref;
        k2 = FindMethodWalk(aptr[1], mn, desc);
      } else {
        k2 = FindMethodWalk(tgt, mn, desc);
      }
      if (k2 < 0) {
        DbgErr1("method not found");
        return 0;
      }
      tgt = k2 >> 16;
      mi = k2 & 0xFFFF;
      // push the frame; the receiver (virtual/special) goes to locals[0]
      c_code[csp] = ex_code;
      c_clen[csp] = ex_clen;
      c_pc[csp] = ex_pc + 3;
      c_nloc[csp] = ex_nloc;
      c_loc[csp] = ex_locals;
      c_cc[csp] = ex_cc;
      if (op == 0xb8) {
        c_sp[csp] = ex_sp - argn;
        csp++;
        ex_locals = MAlloc(cls_m_maxl[tgt][mi] * 8 + 8);
        for (k = 0; k < cls_m_maxl[tgt][mi]; k++) ex_locals[k] = 0;
        for (k = 0; k < argn; k++)
          ex_locals[k] = ex_stack[c_sp[csp - 1] + k];
        ex_sp = c_sp[csp - 1] + argn;
      } else {
        c_sp[csp] = ex_sp - argn - 1;
        csp++;
        ex_locals = MAlloc(cls_m_maxl[tgt][mi] * 8 + 8);
        for (k = 0; k < cls_m_maxl[tgt][mi]; k++) ex_locals[k] = 0;
        ex_locals[0] = ex_stack[c_sp[csp - 1]];
        for (k = 0; k < argn; k++)
          ex_locals[k + 1] = ex_stack[c_sp[csp - 1] + 1 + k];
        ex_sp = c_sp[csp - 1] + argn + 1;
      }
      ex_nloc = cls_m_maxl[tgt][mi];
      ex_cc = tgt;
      ex_code = cls_m_code[tgt][mi];
      ex_clen = cls_m_clen[tgt][mi];
      ex_pc = 0;
    } else if (op == 0xbb) {            // new
      idx = RdC2(ex_pc + 1);
      cval = cls_cp_a[ex_cc][idx];      // Class entries carry the name idx
      cn = CpUtf8(ex_cc, cval);
      tgt = ClsFind(cn);
      if (tgt < 0) {
        JOutStr("Loaded classes:");
        for (k = 0; k < cls_count; k++) { JOutCh(' '); JOutStr(cls_name[k]); }
        JOutCh(10);
        JOutStr("new wanted: "); JOutStr(cn); JOutCh(10);
        DbgErr1("class not found for new");
        return 0;
      }
      ex_stack[ex_sp++] = NewObj(tgt);
      ex_pc += 3;
    } else if (op == 0xbc) {            // newarray
      aref = ex_stack[--ex_sp];
      ex_stack[ex_sp++] = NewArray(aref);
      ex_pc += 2;
    } else if (op == 0xbd) {            // anewarray
      aref = ex_stack[--ex_sp];
      ex_stack[ex_sp++] = NewArray(aref);
      ex_pc += 3;
    } else if (op == 0xbe) {            // arraylength
      aref = ex_stack[--ex_sp];
      aptr = aref;
      ex_stack[ex_sp++] = aptr[1];
      ex_pc++;
    } else if (op == 0xbf) {            // athrow
      DbgErr1("athrow not supported");
      return 0;
    } else if (op == 0xc0) {            // checkcast
      ex_pc += 3;
    } else if (op == 0xc1) {            // instanceof
      aref = ex_stack[--ex_sp];
      idx = RdC2(ex_pc + 1);
      cval = cls_cp_a[ex_cc][idx];      // Class entries carry the name idx
      cn = CpUtf8(ex_cc, cval);
      v = 0;
      if (aref) {
        aptr = aref;
        tgt = ClsFind(cn);
        k = aptr[1];
        while (k >= 0) {
          if (cls_name[k] && StrCmp(cls_name[k], cn) == 0) { v = 1; break; }
          k = cls_super[k];
        }
        if (tgt < 0 && !v) v = 0;
      }
      ex_stack[ex_sp++] = v;
      ex_pc += 3;
    } else if (op == 0xc4) {            // wide
      op2 = ex_code[ex_pc + 1];
      idx = (ex_code[ex_pc + 2] << 8) | ex_code[ex_pc + 3];
      if (op2 == 0x15 || op2 == 0x19) {  // iload/aload
        ex_stack[ex_sp++] = ex_locals[idx];
        ex_pc += 6;
      } else if (op2 == 0x36 || op2 == 0x3a) {  // istore/astore
        ex_locals[idx] = ex_stack[--ex_sp];
        ex_pc += 6;
      } else if (op2 == 0x84) {          // iinc
        cval = (ex_code[ex_pc + 4] << 8) | ex_code[ex_pc + 5];
        if (cval >= 32768) cval -= 65536;
        ex_locals[idx] = S32(ex_locals[idx] + cval);
        ex_pc += 6;
      } else {
        DbgErr1("wide: unsupported");
        return 0;
      }
    } else if (op == 0xc6) {            // ifnull
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v == 0) ex_pc += cval;
      else ex_pc += 3;
    } else if (op == 0xc7) {            // ifnonnull
      v = ex_stack[--ex_sp];
      cval = (ex_code[ex_pc + 1] << 8) | ex_code[ex_pc + 2];
      if (cval >= 32768) cval -= 65536;
      if (v != 0) ex_pc += cval;
      else ex_pc += 3;
    } else {
      DbgErr1("unimplemented opcode");
      return 0;
    }
  }
}

// ---- embedded classes ------------------------------------------------------
// ---- class payload ---------------------------------------------------------
// The compiled classes are NOT embedded: they are read at runtime from
// ::/HC-CLASSES.BIN (count, then len+bytes per class), which keeps the
// interpreter source small and lets the class library grow independently.

U0 JvmRunAll()
{
  I64 i, mi, d, sz = 0;
  U8 buf[64];
  kbuf = FileRead("::/Home/HC-CLASSES.BIN", &sz);
  if (!kbuf) kbuf = FileRead("HC-CLASSES.BIN", &sz);
  if (!kbuf) {
    DbgErr1("no ::/Home/HC-CLASSES.BIN on the boot drive");
    return;
  }
  ParseAll();
  for (i = 0; i < cls_count; i++) {
    mi = FindMethodIn(i, "main", "([Ljava/lang/String;)V");
    if (mi >= 0) {
      Exec(i, mi);
      break;
    }
  }
  // write the captured output for the host-side test comparison
#ifdef __HCC__
  printf("%s", jout);
  {
    U0 *f;
    f = fopen("jvm_out_host.txt", "w");
    fwrite(jout, 1, jout_n, f);
    fclose(f);
  }
#else
  for (d = 'C'; d <= 'P'; d++) {
    StrPrint(buf, "%c:/JVM_OUT.TXT", d);
    if (FileWrite(buf, jout, jout_n) > 0) break;
  }
#endif
}

JvmRunAll;
