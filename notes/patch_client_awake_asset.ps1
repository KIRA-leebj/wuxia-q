param([string]$Db = 'C:\Users\leebj\Documents\Claude\wuxia-q\build\mly\assets\files\heroAwake.db')
# Client heroAwake.db: the awakened look of HA001 / HA052 goes back to the hero's own asset
# (assetId HA909 -> HA001, HA902 -> HA052). Rows are RC4 + zlib (encoding 5), written back the same way.
$bak = 'C:\Users\leebj\Documents\Claude\wuxia-q\backup\heroAwake.db.orig'
if (-not (Test-Path $bak)) { Copy-Item $Db $bak }
$src = @'
using System;
using System.Runtime.InteropServices;
public static class Sq6 {
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_open_v2(byte[] f, out IntPtr db, int flags, IntPtr z);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr st, out IntPtr tail);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_bind_text(IntPtr st, int i, byte[] t, int n, IntPtr d);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_bind_blob(IntPtr st, int i, byte[] b, int n, IntPtr d);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_step(IntPtr st);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern IntPtr sqlite3_column_blob(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_column_bytes(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern long sqlite3_column_int64(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_finalize(IntPtr st);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_close(IntPtr db);
  public static byte[] Rc4(byte[] key, byte[] data) {
    int[] S = new int[256];
    for (int i = 0; i < 256; i++) S[i] = i;
    int j = 0;
    for (int i = 0; i < 256; i++) { j = (j + S[i] + key[i % key.Length]) & 255; int t = S[i]; S[i] = S[j]; S[j] = t; }
    byte[] o = new byte[data.Length]; int a = 0; j = 0;
    for (int n = 0; n < data.Length; n++) { a = (a + 1) & 255; j = (j + S[a]) & 255; int t = S[a]; S[a] = S[j]; S[j] = t; o[n] = (byte)(data[n] ^ S[(S[a] + S[j]) & 255]); }
    return o;
  }
  static byte[] K() { return System.Text.Encoding.ASCII.GetBytes("d30c2c41b808ab97"); }
  // "enc|text"; null when the row is missing
  public static string Read(string path, string name) {
    IntPtr db; var f = System.Text.Encoding.UTF8.GetBytes(path + "\0");
    sqlite3_open_v2(f, out db, 1, IntPtr.Zero);
    var sql = System.Text.Encoding.UTF8.GetBytes("select encoding,value from config where name=?1\0");
    IntPtr st, tail; sqlite3_prepare_v2(db, sql, -1, out st, out tail);
    sqlite3_bind_text(st, 1, System.Text.Encoding.UTF8.GetBytes(name + "\0"), -1, (IntPtr)(-1));
    string res = null;
    if (sqlite3_step(st) == 100) {
      long enc = sqlite3_column_int64(st, 0);
      int n = sqlite3_column_bytes(st, 1); byte[] v = new byte[n];
      Marshal.Copy(sqlite3_column_blob(st, 1), v, 0, n);
      byte[] d = Rc4(K(), v);
      if (enc == 5) {
        using (var ms = new System.IO.MemoryStream(d, 2, d.Length - 2))
        using (var z = new System.IO.Compression.DeflateStream(ms, System.IO.Compression.CompressionMode.Decompress))
        using (var o = new System.IO.MemoryStream()) { z.CopyTo(o); res = enc + "|" + System.Text.Encoding.UTF8.GetString(o.ToArray()); }
      } else res = enc + "|" + System.Text.Encoding.UTF8.GetString(d);
    }
    sqlite3_finalize(st); sqlite3_close(db);
    return res;
  }
  // zlib + RC4, only for rows already stored with encoding 5
  public static string WriteZ(string path, string name, string text) {
    IntPtr db; var f = System.Text.Encoding.UTF8.GetBytes(path + "\0");
    if (sqlite3_open_v2(f, out db, 2, IntPtr.Zero) != 0) return "open failed";
    byte[] plain = System.Text.Encoding.UTF8.GetBytes(text);
    var cmp = new System.IO.MemoryStream();
    cmp.WriteByte(0x78); cmp.WriteByte(0x9C);
    using (var z2 = new System.IO.Compression.DeflateStream(cmp, System.IO.Compression.CompressionMode.Compress, true)) z2.Write(plain, 0, plain.Length);
    uint A = 1, B = 0;
    foreach (byte x in plain) { A = (A + x) % 65521; B = (B + A) % 65521; }
    uint ad = (B << 16) | A;
    cmp.WriteByte((byte)(ad >> 24)); cmp.WriteByte((byte)(ad >> 16)); cmp.WriteByte((byte)(ad >> 8)); cmp.WriteByte((byte)ad);
    byte[] enc = Rc4(K(), cmp.ToArray());
    var up = System.Text.Encoding.UTF8.GetBytes("update config set value=?1 where name=?2 and encoding=5\0");
    IntPtr st, tail; sqlite3_prepare_v2(db, up, -1, out st, out tail);
    sqlite3_bind_blob(st, 1, enc, enc.Length, (IntPtr)(-1));
    sqlite3_bind_text(st, 2, System.Text.Encoding.UTF8.GetBytes(name + "\0"), -1, (IntPtr)(-1));
    int rc = sqlite3_step(st);
    sqlite3_finalize(st); sqlite3_close(db);
    return "rc=" + rc + " len=" + enc.Length;
  }
}
'@
Add-Type -TypeDefinition $src -Language CSharp
$jobs = @(@('HA001', 'HA909'), @('HA052', 'HA902'))
foreach ($jb in $jobs) {
  $tid = $jb[0]; $awk = $jb[1]
  $cur = [Sq6]::Read($Db, $tid)
  if (-not $cur -or -not $cur.StartsWith('5|')) { Write-Output ($tid + ': unexpected row ' + $cur); continue }
  $text = $cur.Substring(2)
  $old = '"assetId":"' + $awk + '"'
  $new = '"assetId":"' + $tid + '"'
  $n = ([regex]::Matches($text, [regex]::Escape($old))).Count
  if ($n -ne 1) { Write-Output ($tid + ': pattern count ' + $n); continue }
  Write-Output ($tid + ': ' + [Sq6]::WriteZ($Db, $tid, $text.Replace($old, $new)))
  $chk = [Sq6]::Read($Db, $tid)
  Write-Output ('  verify: ...' + $chk.Substring($chk.IndexOf('"assetId"')))
}
