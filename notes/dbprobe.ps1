param([string]$Db = 'C:\Users\leebj\Documents\Claude\wuxia-q\build\mly\assets\files\equips.db', [string]$Key = 'EA575')
# print raw info for one config row: name, idx, encoding, blob length, decoded JSON
$src = @'
using System;
using System.Runtime.InteropServices;
public static class Sq {
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_open_v2(byte[] f, out IntPtr db, int flags, IntPtr z);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr st, out IntPtr tail);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_bind_text(IntPtr st, int i, byte[] t, int n, IntPtr d);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_step(IntPtr st);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern IntPtr sqlite3_column_blob(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_column_bytes(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern long sqlite3_column_int64(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern IntPtr sqlite3_column_text(IntPtr st, int i);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_finalize(IntPtr st);
  [DllImport("winsqlite3.dll", CallingConvention=CallingConvention.Cdecl)] public static extern int sqlite3_close(IntPtr db);
  public static byte[] ColBlob(IntPtr st, int i) { int n = sqlite3_column_bytes(st, i); byte[] b = new byte[n]; if (n > 0) Marshal.Copy(sqlite3_column_blob(st, i), b, 0, n); return b; }
  public static byte[] Rc4(byte[] key, byte[] data) {
    int[] S = new int[256];
    for (int i = 0; i < 256; i++) S[i] = i;
    int j = 0;
    for (int i = 0; i < 256; i++) { j = (j + S[i] + key[i % key.Length]) & 255; int t = S[i]; S[i] = S[j]; S[j] = t; }
    byte[] o = new byte[data.Length]; int a = 0; j = 0;
    for (int n = 0; n < data.Length; n++) { a = (a + 1) & 255; j = (j + S[a]) & 255; int t = S[a]; S[a] = S[j]; S[j] = t; o[n] = (byte)(data[n] ^ S[(S[a] + S[j]) & 255]); }
    return o;
  }
  public static string Probe(string path, string name) {
    IntPtr db; var f = System.Text.Encoding.UTF8.GetBytes(path + "\0");
    if (sqlite3_open_v2(f, out db, 1, IntPtr.Zero) != 0) return "open failed";
    var sql = System.Text.Encoding.UTF8.GetBytes("select name,idx,encoding,value from config where name=?1\0");
    IntPtr st; IntPtr tail;
    if (sqlite3_prepare_v2(db, sql, -1, out st, out tail) != 0) { sqlite3_close(db); return "prepare failed"; }
    var nb = System.Text.Encoding.UTF8.GetBytes(name + "\0");
    sqlite3_bind_text(st, 1, nb, -1, (IntPtr)(-1));
    string res = "no row";
    if (sqlite3_step(st) == 100) {
      long idx = sqlite3_column_int64(st, 1);
      long enc = sqlite3_column_int64(st, 2);
      byte[] v = ColBlob(st, 3);
      var key = System.Text.Encoding.ASCII.GetBytes("d30c2c41b808ab97");
      byte[] d = Rc4(key, v);
      res = "idx=" + idx + " enc=" + enc + " len=" + v.Length + " head=" + BitConverter.ToString(d, 0, Math.Min(4, d.Length));
      if (d.Length > 2 && d[0] == 0x78) {
        using (var ms = new System.IO.MemoryStream(d, 2, d.Length - 2))
        using (var z = new System.IO.Compression.DeflateStream(ms, System.IO.Compression.CompressionMode.Decompress))
        using (var o = new System.IO.MemoryStream()) { z.CopyTo(o); res += " text=" + System.Text.Encoding.UTF8.GetString(o.ToArray()); }
      } else res += " text=" + System.Text.Encoding.UTF8.GetString(d);
    }
    sqlite3_finalize(st); sqlite3_close(db);
    return res;
  }
}
'@
Add-Type -TypeDefinition $src -Language CSharp
[Sq]::Probe($Db, $Key)
