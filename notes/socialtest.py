# -*- coding: utf-8 -*-
# Protocol test for the arena / rob / grudge / chat handlers (types 136..175, 76, 77, 82, 89..102).
import socket, struct, json, re

HOST, PORT = '127.0.0.1', 8081
KEY = b'd30c2c41b808ab97'

def rc4(key, data):
    S = list(range(256)); j = 0
    for i in range(256):
        j = (j + S[i] + key[i % len(key)]) & 0xFF; S[i], S[j] = S[j], S[i]
    i = j = 0; out = bytearray(len(data))
    for n in range(len(data)):
        i = (i + 1) & 0xFF; j = (j + S[i]) & 0xFF; S[i], S[j] = S[j], S[i]
        out[n] = data[n] ^ S[(S[i] + S[j]) & 0xFF]
    return bytes(out)

def send(type_, payload, num=1):
    body = rc4(KEY, payload.encode())
    frame = struct.pack('>IIHB', 11 + len(body), num, type_, 2) + body
    s = socket.create_connection((HOST, PORT), timeout=10); s.settimeout(10)
    s.sendall(frame)
    lh = b''
    while len(lh) < 4:
        c = s.recv(4 - len(lh))
        if not c: return None
        lh += c
    length = struct.unpack('>I', lh)[0]
    rest = b''
    while len(rest) < length - 4:
        c = s.recv(length - 4 - len(rest))
        if not c: break
        rest += c
    s.close()
    enc = rest[6]; p = rest[7:]
    if enc == 2: p = rc4(KEY, p)
    return p.decode('utf-8', 'replace')

def brief(js, keys):
    try:
        o = json.loads(js)
    except Exception:
        return js[:160]
    out = {}
    for k in keys:
        if k in o:
            v = o[k]
            out[k] = ('[%d items]' % len(v)) if isinstance(v, list) else v
    return json.dumps(out, ensure_ascii=False)[:220]

def t(name, type_, payload, keys):
    r = send(type_, payload)
    if r is None:
        print('[NO-RESP] %-24s type=%d' % (name, type_)); return
    ok = '"success":true' in r
    print('[%s] %-24s type=%-4d %s' % ('OK ' if ok else 'FAIL', name, type_, brief(r, keys)))

print("=== arena ===")
t('arena rivals(136)', 136, '{"clientTime":1,"top10":true}', ['success', 'top10', 'rivals'])
t('arena list(138)', 138, '{"page":0}', ['success', 'arenaRank', 'players', 'pageCount'])
t('arena refresh(139)', 139, '{}', ['success', 'arena'])
t('arena history(141)', 141, '{}', ['success', 'history', 'arena'])
t('arena audience(172)', 172, '{"reg":true}', ['success', 'arena'])
t('arena bonus(174)', 174, '{}', ['success', 'bonus', 'chief'])
t('arena gbonus(175)', 175, '{}', ['success', 'bonus'])

# pick a rival id from the 136 reply to fight
r = send(136, '{"clientTime":1,"top10":true}')
rv = json.loads(r)
rid = (rv.get('rivals') or [{}])[0].get('id', 'RN001')
print("=== combat (rival %s) ===" % rid)
t('arena combat(137)', 137, json.dumps({'enemyId': rid, 'data': {}}), ['success', 'win', 'arenaScoreAward', 'arena', 'rounds', 'heroes'])

print("=== rob / grudge ===")
t('rob rivals(76)', 76, '{}', ['success', 'rivals'])
t('rob combat(77)', 77, json.dumps({'enemyId': rid, 'data': {}}), ['success', 'win', 'rounds', 'chief'])
t('get rivals(90)', 90, '{}', ['success', 'rivals'])
t('add rival(89)', 89, json.dumps({'enemyId': rid}), ['success'])
t('rival fight(101)', 101, json.dumps({'enemyId': rid, 'data': {}}), ['success', 'win', 'rounds'])
t('remove rival(102)', 102, json.dumps({'enemyId': rid}), ['success'])

print("=== chat ===")
t('chat(82)', 82, json.dumps({'content': 'hello', 'channel': 0}), ['success', 'messages', 'msg'])
print('done')
