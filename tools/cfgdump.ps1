param(
  [Parameter(Mandatory=$true, Position=0)][string]$Name,
  [string]$OutDir = "C:\Users\leebj\Documents\Claude\wuxia-q\decomp\cfg",
  [string]$FilesDir = "C:\Users\leebj\Documents\Claude\wuxia-q\build\mly\assets\files"
)
# Dump a game config db (sqlite table config(name, idx, value, encoding)) to <OutDir>\<Name>.txt,
# one row per line: name<TAB>decoded value. Values are RC4(key d30c2c41b808ab97) + zlib.
# Usage: cfgdump.ps1 heroes      (or "all" for every *.db)
$src = @'
using System;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Collections.Generic;

public static class CfgDump {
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
  public static int Dump(string dbPath, string outPath) {
    byte[] f = File.ReadAllBytes(dbPath);
    byte[] key = Encoding.ASCII.GetBytes("d30c2c41b808ab97");
    int pageSize = (f[16] << 8) | f[17]; if (pageSize == 1) pageSize = 65536;
    int usable = pageSize - f[20];
    int nPages = f.Length / pageSize;
    var lines = new List<string>();
    for (int pg = 0; pg < nPages; pg++) {
      int baseOff = pg * pageSize;
      int h = baseOff + (pg == 0 ? 100 : 0);
      if (f[h] != 0x0D) continue;
      int nCells = (f[h + 3] << 8) | f[h + 4];
      for (int c = 0; c < nCells; c++) {
        try {
          int cp = baseOff + ((f[h + 8 + c * 2] << 8) | f[h + 9 + c * 2]);
          int p = cp;
          long payload = Varint(f, ref p);
          Varint(f, ref p);
          int X = usable - 35;
          int local;
          if (payload <= X) local = (int)payload;
          else {
            int M = ((usable - 12) * 32 / 255) - 23;
            int K = M + (int)((payload - M) % (usable - 4));
            local = K <= X ? K : M;
          }
          byte[] rec = new byte[payload];
          Array.Copy(f, p, rec, 0, local);
          int got = local;
          if (local < payload) {
            int ov = (f[p + local] << 24) | (f[p + local + 1] << 16) | (f[p + local + 2] << 8) | f[p + local + 3];
            while (ov != 0 && got < payload) {
              int o = (ov - 1) * pageSize;
              int next = (f[o] << 24) | (f[o + 1] << 16) | (f[o + 2] << 8) | f[o + 3];
              int n = (int)Math.Min(usable - 4, payload - got);
              Array.Copy(f, o + 4, rec, got, n);
              got += n; ov = next;
            }
          }
          int q = 0;
          long hs = Varint(rec, ref q);
          var types = new List<long>();
          while (q < hs) types.Add(Varint(rec, ref q));
          if (types.Count != 4) continue;
          int d = (int)hs;
          string name = Encoding.UTF8.GetString(rec, d, SerialLen(types[0])); d += SerialLen(types[0]);
          d += SerialLen(types[1]);
          int vl = SerialLen(types[2]);
          byte[] val = new byte[vl]; Array.Copy(rec, d, val, 0, vl);
          string text;
          byte[] dec = Rc4(key, val);
          if (vl > 2 && dec[0] == 0x78) {
            using (var ms = new MemoryStream(dec, 2, dec.Length - 2))
            using (var z = new DeflateStream(ms, CompressionMode.Decompress))
            using (var outMs = new MemoryStream()) { z.CopyTo(outMs); text = Encoding.UTF8.GetString(outMs.ToArray()); }
          } else if (vl > 0 && (dec[0] == 0x7B || dec[0] == 0x5B)) {
            // short values are RC4 only (not compressed)
            text = Encoding.UTF8.GetString(dec);
          } else {
            text = "<raw> " + Encoding.UTF8.GetString(val);
          }
          lines.Add(name + "\t" + text.Replace("\r", "").Replace("\n", " "));
        } catch (Exception e) { lines.Add("<error page " + pg + " cell " + c + "> " + e.Message); }
      }
    }
    lines.Sort(StringComparer.Ordinal);
    File.WriteAllLines(outPath, lines.ToArray(), new UTF8Encoding(false));
    return lines.Count;
  }
}
'@
Add-Type -TypeDefinition $src -Language CSharp
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Force $OutDir | Out-Null }
$dbs = @()
if ($Name -eq 'all') { $dbs = @(Get-ChildItem $FilesDir -Filter '*.db' | ForEach-Object { $_.BaseName }) } else { $dbs = @($Name) }
foreach ($d in $dbs) {
  $n = [CfgDump]::Dump((Join-Path $FilesDir ($d + '.db')), (Join-Path $OutDir ($d + '.txt')))
  "{0}: {1} rows" -f $d, $n
}
