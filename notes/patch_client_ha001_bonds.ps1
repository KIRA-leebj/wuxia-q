param([string]$Db = 'C:\Users\leebj\Documents\Claude\wuxia-q\build\mly\assets\files\marriages.db')
# Client marriages.db: HA001 bonds: MA3030 -> EA785, MA104 -> EA788, MA5009 -> SA636 (dex +200%, fixed values).
# This row is stored with encoding 4 (RC4 only, no zlib); it is written back the same way.
$bak = 'C:\Users\leebj\Documents\Claude\wuxia-q\backup\marriages.db.orig'
if (-not (Test-Path $bak)) { Copy-Item $Db $bak }
$src = @'
using System;
using System.Runtime.InteropServices;
public static class Sq5 {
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
  // returns "enc|text" for a row stored RC4-only; null when missing
  public static string ReadPlain(string path, string name) {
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
      res = enc + "|" + System.Text.Encoding.UTF8.GetString(Rc4(K(), v));
    }
    sqlite3_finalize(st); sqlite3_close(db);
    return res;
  }
  public static string WritePlain(string path, string name, string text) {
    IntPtr db; var f = System.Text.Encoding.UTF8.GetBytes(path + "\0");
    if (sqlite3_open_v2(f, out db, 2, IntPtr.Zero) != 0) return "open failed";
    byte[] enc = Rc4(K(), System.Text.Encoding.UTF8.GetBytes(text));
    var up = System.Text.Encoding.UTF8.GetBytes("update config set value=?1 where name=?2 and encoding=4\0");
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
$rows = @(
  @{ id = 'MA104';  old = '4|{"tid":"MA104","name":"str_MA104_name","type":"equip","group":["EA545","EA520"],"benefit":{"cm":48.0}}';
     new = '{"tid":"MA104","name":"str_MA104_name","type":"equip","group":["EA788"],"benefit":{"dex":2.0,"tuxi":2000.0,"huti":2000.0,"houjia":2000.0}}' },
  @{ id = 'MA3030'; old = '4|{"tid":"MA3030","name":"str_MA3030_name","type":"equip","group":["EB124","EA524"],"benefit":{"tuxi":220.0,"huti":928.0}}';
     new = '{"tid":"MA3030","name":"str_MA3030_name","type":"equip","group":["EA785"],"benefit":{"dex":2.0,"tuxi":2000.0,"huti":2000.0,"podan":2000.0}}' },
  @{ id = 'MA5009'; old = $null;
     new = '{"tid":"MA5009","name":"str_MA5009_name","type":"skill","group":["SA636"],"benefit":{"dex":2.0,"tuxi":2000.0,"hunhou":2000.0,"houjia":2000.0}}' }
)
foreach ($r in $rows) {
  $cur = [Sq5]::ReadPlain($Db, $r.id)
  if ($r.old -and $cur -ne $r.old) { Write-Output ('unexpected ' + $r.id + ': ' + $cur); exit 1 }
  Write-Output ($r.id + ' cur: ' + $cur)
  Write-Output ([Sq5]::WritePlain($Db, $r.id, $r.new))
  Write-Output ('verify: ' + [Sq5]::ReadPlain($Db, $r.id))
}
