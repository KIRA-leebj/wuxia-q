param([string]$Db = 'C:\Users\leebj\Documents\Claude\wuxia-q\build\mly\assets\files\equips.db')
# Rewrite the EA575 row of the client equips.db: growth copied from EA843 (勾践剑),
# benefit -> ap 2.0 (200%) + houjia 2000. Original db kept once under backup\.
$bak = 'C:\Users\leebj\Documents\Claude\wuxia-q\backup\equips.db.orig'
if (-not (Test-Path $bak)) { Copy-Item $Db $bak }
$src = @'
using System;
using System.Runtime.InteropServices;
public static class Sq2 {
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_open_v2(byte[] f, out IntPtr db, int flags, IntPtr z);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr st, out IntPtr tail);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_bind_text(IntPtr st, int i, byte[] t, int n, IntPtr d);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_bind_blob(IntPtr st, int i, byte[] b, int n, IntPtr d);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_step(IntPtr st);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern IntPtr sqlite3_column_blob(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_column_bytes(IntPtr st, int i);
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
  public static string Patch(string path, string name) {
    IntPtr db; var f = System.Text.Encoding.UTF8.GetBytes(path + "\0");
    if (sqlite3_open_v2(f, out db, 2, IntPtr.Zero) != 0) return "open failed";
    // read
    var sql = System.Text.Encoding.UTF8.GetBytes("select value from config where name=?1\0");
    IntPtr st, tail;
    if (sqlite3_prepare_v2(db, sql, -1, out st, out tail) != 0) return "prepare failed";
    sqlite3_bind_text(st, 1, System.Text.Encoding.UTF8.GetBytes(name + "\0"), -1, (IntPtr)(-1));
    if (sqlite3_step(st) != 100) { sqlite3_finalize(st); return "no row"; }
    int n = sqlite3_column_bytes(st, 0); byte[] v = new byte[n];
    Marshal.Copy(sqlite3_column_blob(st, 0), v, 0, n);
    sqlite3_finalize(st);
    var key = System.Text.Encoding.ASCII.GetBytes("d30c2c41b808ab97");
    byte[] d = Rc4(key, v);
    string text;
    using (var ms = new System.IO.MemoryStream(d, 2, d.Length - 2))
    using (var z = new System.IO.Compression.DeflateStream(ms, System.IO.Compression.CompressionMode.Decompress))
    using (var o = new System.IO.MemoryStream()) { z.CopyTo(o); text = System.Text.Encoding.UTF8.GetString(o.ToArray()); }
    string a1 = "\"mainAttr\":{\"type\":\"ap\",\"initMin\":71,\"initMax\":93,\"upgradeMin\":8.48,\"upgradeMax\":11.31}";
    string b1 = "\"benefit\":{\"hp\":0.39,\"huti\":300}";
    string a2 = "\"mainAttr\":{\"type\":\"ap\",\"initMin\":138,\"initMax\":176,\"upgradeMin\":16.6,\"upgradeMax\":20.6}";
    string b2 = "\"benefit\":{\"ap\":2.0,\"houjia\":2000}";
    if (text.IndexOf(a1) < 0 || text.IndexOf(b1) < 0) return "pattern missing";
    text = text.Replace(a1, a2).Replace(b1, b2);
    byte[] plain = System.Text.Encoding.UTF8.GetBytes(text);
    var cmp = new System.IO.MemoryStream();
    cmp.WriteByte(0x78); cmp.WriteByte(0x9C);
    using (var z2 = new System.IO.Compression.DeflateStream(cmp, System.IO.Compression.CompressionMode.Compress, true)) z2.Write(plain, 0, plain.Length);
    uint A = 1, B = 0;
    foreach (byte x in plain) { A = (A + x) % 65521; B = (B + A) % 65521; }
    uint ad = (B << 16) | A;
    cmp.WriteByte((byte)(ad >> 24)); cmp.WriteByte((byte)(ad >> 16)); cmp.WriteByte((byte)(ad >> 8)); cmp.WriteByte((byte)ad);
    byte[] enc = Rc4(key, cmp.ToArray());
    // write
    var up = System.Text.Encoding.UTF8.GetBytes("update config set value=?1 where name=?2\0");
    if (sqlite3_prepare_v2(db, up, -1, out st, out tail) != 0) return "prepare update failed";
    sqlite3_bind_blob(st, 1, enc, enc.Length, (IntPtr)(-1));
    sqlite3_bind_text(st, 2, System.Text.Encoding.UTF8.GetBytes(name + "\0"), -1, (IntPtr)(-1));
    int rc = sqlite3_step(st);
    sqlite3_finalize(st); sqlite3_close(db);
    return "updated rc=" + rc + " newlen=" + enc.Length;
  }
  public static string Check(string path, string name) {
    IntPtr db; var f = System.Text.Encoding.UTF8.GetBytes(path + "\0");
    if (sqlite3_open_v2(f, out db, 1, IntPtr.Zero) != 0) return "open failed";
    var sql = System.Text.Encoding.UTF8.GetBytes("select value from config where name=?1\0");
    IntPtr st, tail;
    sqlite3_prepare_v2(db, sql, -1, out st, out tail);
    sqlite3_bind_text(st, 1, System.Text.Encoding.UTF8.GetBytes(name + "\0"), -1, (IntPtr)(-1));
    string res = "no row";
    if (sqlite3_step(st) == 100) {
      int n = sqlite3_column_bytes(st, 0); byte[] v = new byte[n];
      Marshal.Copy(sqlite3_column_blob(st, 0), v, 0, n);
      byte[] d = Rc4(System.Text.Encoding.ASCII.GetBytes("d30c2c41b808ab97"), v);
      using (var ms = new System.IO.MemoryStream(d, 2, d.Length - 2))
      using (var z = new System.IO.Compression.DeflateStream(ms, System.IO.Compression.CompressionMode.Decompress))
      using (var o = new System.IO.MemoryStream()) { z.CopyTo(o); var t = System.Text.Encoding.UTF8.GetString(o.ToArray()); res = t.Substring(0, Math.Min(330, t.Length)); }
    }
    sqlite3_finalize(st); sqlite3_close(db);
    return res;
  }
}
'@
Add-Type -TypeDefinition $src -Language CSharp
[Sq2]::Patch($Db, 'EA575')
'--- verify ---'
[Sq2]::Check($Db, 'EA575')
