param(
  [string]$Db = "C:\Users\leebj\Documents\Claude\wuxia-q\build\mly\assets\files\zones.db",
  [switch]$DryRun
)
# Rename zones in zones.db in place: zone N -> "0000N" (account-style names).
# Values are RC4 only (short rows are not zlib-compressed), so we write a JSON of the
# exact same byte length (padded with spaces between tokens) and the sqlite structure
# is untouched. Rows that are compressed or would not fit are skipped and reported.
$src = @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;

public static class ZoneName {
  static byte[] Rc4(byte[] key, byte[] data) {
    int[] S = new int[256];
    for (int i = 0; i < 256; i++) S[i] = i;
    int j = 0;
    for (int i = 0; i < 256; i++) { j = (j + S[i] + key[i % key.Length]) & 255; int t = S[i]; S[i] = S[j]; S[j] = t; }
    byte[] o = new byte[data.Length];
    int a = 0; j = 0;
    for (int n = 0; n < data.Length; n++) {
      a = (a + 1) & 255; j = (j + S[a]) & 255; int t = S[a]; S[a] = S[j]; S[j] = t;
      o[n] = (byte)(data[n] ^ S[(S[a] + S[j]) & 255]);
    }
    return o;
  }
  static long Varint(byte[] b, ref int p) {
    long v = 0;
    for (int i = 0; i < 9; i++) {
      byte c = b[p++];
      if (i == 8) { v = (v << 8) | (uint)c; break; }
      v = (v << 7) | (uint)(c & 0x7f);
      if ((c & 0x80) == 0) break;
    }
    return v;
  }
  static int SerialLen(long t) {
    if (t == 0 || t == 8 || t == 9) return 0;
    if (t == 1) return 1; if (t == 2) return 2; if (t == 3) return 3; if (t == 4) return 4;
    if (t == 5) return 6; if (t == 6 || t == 7) return 8;
    if (t >= 12) return (int)((t - 12) / 2);
    return 0;
  }
  public static string Patch(string dbPath, bool dry) {
    byte[] f = File.ReadAllBytes(dbPath);
    byte[] key = Encoding.ASCII.GetBytes("d30c2c41b808ab97");
    int pageSize = (f[16] << 8) | f[17]; if (pageSize == 1) pageSize = 65536;
    int usable = pageSize - f[20];
    int nPages = f.Length / pageSize;
    int done = 0, skipped = 0;
    var sb = new StringBuilder();
    for (int pg = 0; pg < nPages; pg++) {
      int baseOff = pg * pageSize;
      int h = baseOff + (pg == 0 ? 100 : 0);
      if (f[h] != 0x0D) continue;
      int nCells = (f[h + 3] << 8) | f[h + 4];
      for (int c = 0; c < nCells; c++) {
        int cp = baseOff + ((f[h + 8 + c * 2] << 8) | f[h + 9 + c * 2]);
        int p = cp;
        long payload = Varint(f, ref p);
        Varint(f, ref p);
        if (payload > usable - 35) { skipped++; continue; }
        int recStart = p;
        int q = p;
        long hs = Varint(f, ref q);
        var types = new List<long>();
        while (q < recStart + hs) types.Add(Varint(f, ref q));
        if (types.Count != 4) continue;
        int d = recStart + (int)hs;
        d += SerialLen(types[0]);
        long idx = 0;
        if (types[1] == 8) idx = 0; else if (types[1] == 9) idx = 1;
        else { int il = SerialLen(types[1]); for (int k = 0; k < il; k++) idx = (idx << 8) | f[d + k]; }
        d += SerialLen(types[1]);
        int vl = SerialLen(types[2]);
        byte[] val = new byte[vl]; Array.Copy(f, d, val, 0, vl);
        byte[] dec = Rc4(key, val);
        if (vl < 10 || dec[0] != 0x7B) { skipped++; sb.AppendLine("skip idx=" + idx + " len=" + vl); continue; }
        string old = Encoding.UTF8.GetString(dec);
        int i1 = old.IndexOf("\"name\":\"");
        if (i1 < 0) { skipped++; sb.AppendLine("skip(no name) idx=" + idx); continue; }
        int s = i1 + 8;
        int e = old.IndexOf('"', s);
        string nn = (idx + 1).ToString("D5");
        string head = old.Substring(0, s) + nn + "\"";
        string tail = old.Substring(e + 1);
        int pad = vl - Encoding.UTF8.GetByteCount(head) - Encoding.UTF8.GetByteCount(tail);
        if (pad < 0) { skipped++; sb.AppendLine("skip(too long) idx=" + idx); continue; }
        // tail starts with ',' -> put the padding after that comma
        string neu;
        if (tail.Length > 0 && tail[0] == ',') neu = head + "," + new string(' ', pad) + tail.Substring(1);
        else neu = head + new string(' ', pad) + tail;
        byte[] nb = Encoding.UTF8.GetBytes(neu);
        if (nb.Length != vl) { skipped++; sb.AppendLine("skip(len) idx=" + idx); continue; }
        byte[] enc = Rc4(key, nb);
        Array.Copy(enc, 0, f, d, vl);
        done++;
        if (idx <= 3) sb.AppendLine("idx=" + idx + " [" + old + "] -> [" + neu + "]");
      }
    }
    if (!dry) File.WriteAllBytes(dbPath, f);
    sb.AppendLine("patched=" + done + " skipped=" + skipped + (dry ? " (dry run)" : ""));
    return sb.ToString();
  }
}
'@
Add-Type -TypeDefinition $src -Language CSharp
[ZoneName]::Patch($Db, [bool]$DryRun)
