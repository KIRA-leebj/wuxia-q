#!/usr/bin/env python
# Copy the server-side cfg reality into the CLIENT config dbs on a device.
#
# Why: the two halves are edited separately (see docs/修改装备附加属性-缘分-模型.md). The server gets
# decomp/cfg/*.txt, the client gets build/mly/assets/files/*.db (SQLite, value = RC4(+zlib) JSON blob).
# Editing only the server leaves the client showing old numbers, old condition text and old models.
#
# The script pulls the three dbs off the DEVICE (the client reads the copies under
# /data/data/<pkg>/files/dhjh/01/files/, not the ones inside the APK), rewrites the rows whose
# server cfg changed, and writes them back into BOTH packages.
#
#   python tools/patch_client_dbs.py pull          # copy the 3 dbs off the device into %TEMP%\clientfix
#   python tools/patch_client_dbs.py patch         # apply the server cfg values (backups kept)
#   python tools/patch_client_dbs.py push          # install into com.wxqzmhscb.mly and .mly2
#   python tools/patch_client_dbs.py verify        # decode and print the rows
#   python tools/patch_client_dbs.py apk <src.apk> <out.apk>
#                                                  # repack a release APK with the patched dbs
#
# adb is the MuMu one: C:\Program Files\Netease\MuMu\nx_main\adb.exe (override with WXQ_ADB).
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import zipfile
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, 'decomp', 'cfg')
DEV = os.environ.get('WXQ_DEV', '127.0.0.1:16416')
ADB = os.environ.get('WXQ_ADB', r'C:\Program Files\Netease\MuMu\nx_main\adb.exe')
WORK = os.path.join(tempfile.gettempdir(), 'clientfix')
KEY = b'd30c2c41b808ab97'
PKGS = [('com.wxqzmhscb.mly', 'u0_a41'), ('com.wxqzmhscb.mly2', 'u0_a43')]
REL = '/data/data/{pkg}/files/dhjh/01/files/{db}.db'

# which rows to sync, and which keys of each row come from the server cfg
PLAN = {
    'equips': [('equips.txt', 'EA575', ['benefit', 'mainAttr', 'tpConfig'])],
    'marriages': [('marriages.txt', 'MA3534', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA5093', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA5122', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA3069', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA3068', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA3015', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA1021', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA1012', ['type', 'group', 'benefit']),
                  ('marriages.txt', 'MA043', ['type', 'group', 'benefit'])],
    'heroAwake': [('heroAwake.txt', 'HA052', ['assetId']),
                  ('heroAwake.txt', 'HA001', ['assetId'])],
}


def rc4(data, key):
    s = list(range(256))
    j = 0
    for i in range(256):
        j = (j + s[i] + key[i % len(key)]) & 0xFF
        s[i], s[j] = s[j], s[i]
    out = bytearray()
    i = j = 0
    for c in data:
        i = (i + 1) & 0xFF
        j = (j + s[i]) & 0xFF
        s[i], s[j] = s[j], s[i]
        out.append(c ^ s[(s[i] + s[j]) & 0xFF])
    return bytes(out)


def decode(level, raw):
    d = rc4(bytes(raw) if not isinstance(raw, str) else raw.encode('latin1'), KEY)
    if level == 5:
        d = zlib.decompress(d)
    return d


def encode(level, plain):
    if level == 5:
        return rc4(zlib.compress(plain, 6), KEY)
    return rc4(plain, KEY)


def adb(*args, check=False):
    cmd = [ADB, '-s', DEV] + list(args)
    p = subprocess.run(cmd, capture_output=True, text=True, errors='replace')
    if check and p.returncode != 0:
        raise SystemExit('adb failed: %s\n%s' % (' '.join(cmd), p.stderr))
    return p.stdout


def server_row(cfgf, tid):
    with open(os.path.join(CFG, cfgf), encoding='utf-8') as f:
        for line in f:
            parts = line.rstrip('\n').split('\t', 1)
            if parts[0] == tid:
                return json.loads(parts[1])
    raise SystemExit('server cfg row %s not found in %s' % (tid, cfgf))


def pull():
    os.makedirs(WORK, exist_ok=True)
    adb('root')
    for db in PLAN:
        src = REL.format(pkg=PKGS[0][0], db=db)
        adb('shell', 'cp %s /data/local/tmp/%s.db; chmod 644 /data/local/tmp/%s.db' % (src, db, db))
        out = os.path.join(WORK, db + '.db')
        adb('pull', '/data/local/tmp/%s.db' % db, out)
        print('pulled %-10s -> %s' % (db, out))


def patch():
    for db, items in PLAN.items():
        p = os.path.join(WORK, db + '.db')
        if not os.path.exists(p):
            raise SystemExit('%s missing - run "pull" first' % p)
        bak = p + '.orig'
        if not os.path.exists(bak):
            shutil.copy2(p, bak)
        con = sqlite3.connect(p)
        cur = con.cursor()
        for cfgf, tid, keys in items:
            cur.execute('select encoding,value from config where name=?', (tid,))
            row = cur.fetchone()
            if not row:
                print('%-10s %-8s NOT FOUND' % (db, tid))
                continue
            lvl = row[0]
            cli = json.loads(decode(lvl, row[1]))
            srv = server_row(cfgf, tid)
            changed = []
            for k in keys:
                if cli.get(k) != srv.get(k):
                    cli[k] = srv[k]
                    changed.append(k)
            if not changed:
                print('%-10s %-8s already up to date' % (db, tid))
                continue
            raw = json.dumps(cli, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
            cur.execute('update config set value=? where name=?', (sqlite3.Binary(encode(lvl, raw)), tid))
            # read back and compare, so a bad encoding/write cannot slip through unnoticed
            cur.execute('select encoding,value from config where name=?', (tid,))
            lv2, r2 = cur.fetchone()
            chk = json.loads(decode(lv2, r2))
            ok = all(chk.get(k) == srv.get(k) for k in keys)
            print('%-10s %-8s %-22s enc=%d  readback=%s' % (db, tid, ','.join(changed), lvl, 'OK' if ok else 'FAIL'))
        con.commit()
        con.close()


def push():
    for pkg, owner in PKGS:
        for db in PLAN:
            adb('push', os.path.join(WORK, db + '.db'), '/data/local/tmp/fix_%s.db' % db)
            dst = REL.format(pkg=pkg, db=db)
            adb('shell', 'am force-stop %s' % pkg)
            adb('shell', 'cp /data/local/tmp/fix_%s.db %s; chown %s:%s %s; chmod 600 %s'
                % (db, dst, owner, owner, dst, dst))
        out = adb('shell', ';'.join('md5sum ' + REL.format(pkg=pkg, db=d) for d in PLAN))
        print('--- %s ---\n%s' % (pkg, out.strip()))


def verify():
    for db, items in PLAN.items():
        for _cfgf, tid, keys in items:
            con = sqlite3.connect(os.path.join(WORK, db + '.db'))
            cur = con.cursor()
            cur.execute('select encoding,value from config where name=?', (tid,))
            lvl, val = cur.fetchone()
            con.close()
            j = json.loads(decode(lvl, val))
            print('%-10s %-8s %s' % (db, tid, json.dumps({k: j.get(k) for k in keys}, ensure_ascii=False)[:200]))


def apk(src, dst):
    repl = {('assets/files/%s.db' % db): os.path.join(WORK, db + '.db') for db in PLAN}
    zin = zipfile.ZipFile(src, 'r')
    names = [i.filename for i in zin.infolist()]
    missing = [k for k in repl if k not in names]
    if missing:
        raise SystemExit('entries missing from the APK: %s' % missing)
    zout = zipfile.ZipFile(dst, 'w', zipfile.ZIP_DEFLATED)
    n = 0
    for item in zin.infolist():
        data = zin.read(item.filename)
        if item.filename in repl:
            data = open(repl[item.filename], 'rb').read()
            n += 1
            print('replaced %-30s -> %d bytes' % (item.filename, len(data)))
        zi = zipfile.ZipInfo(item.filename, date_time=item.date_time)
        zi.compress_type = item.compress_type
        zi.external_attr = item.external_attr
        zi.internal_attr = item.internal_attr
        zi.create_system = item.create_system
        zout.writestr(zi, data)
    zin.close()
    zout.close()
    print('rewrote %d db(s) into %s (%.1f MB); sign it next' % (n, dst, os.path.getsize(dst) / 1048576))


if __name__ == '__main__':
    if len(sys.argv) < 2:
        raise SystemExit(__doc__ or 'usage: pull|patch|push|verify|apk <src> <out>')
    cmd = sys.argv[1]
    if cmd == 'pull':
        pull()
    elif cmd == 'patch':
        patch()
    elif cmd == 'push':
        push()
    elif cmd == 'verify':
        verify()
    elif cmd == 'apk' and len(sys.argv) == 4:
        apk(sys.argv[2], sys.argv[3])
    else:
        raise SystemExit('usage: pull|patch|push|verify|apk <src.apk> <out.apk>')
