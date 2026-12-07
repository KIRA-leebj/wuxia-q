# -*- coding: utf-8 -*-
# Protocol-level test of the new equip/skill button handlers in server2.ps1.
# Sends each button's exact RPC frame over TCP 8081 and prints the response.
import socket, struct, sys, json

HOST, PORT = '127.0.0.1', 8081
KEY = b'd30c2c41b808ab97'

def rc4(key, data):
    S = list(range(256)); j = 0
    for i in range(256):
        j = (j + S[i] + key[i % len(key)]) & 0xFF
        S[i], S[j] = S[j], S[i]
    i = j = 0
    out = bytearray(len(data))
    for n in range(len(data)):
        i = (i + 1) & 0xFF
        j = (j + S[i]) & 0xFF
        S[i], S[j] = S[j], S[i]
        out[n] = data[n] ^ S[(S[i] + S[j]) & 0xFF]
    return bytes(out)

def frame(number, type_, payload_json):
    payload = rc4(KEY, payload_json.encode('utf-8'))
    length = 11 + len(payload)
    return struct.pack('>IIHB', length, number, type_, 2) + payload

def parse_response(data):
    # data = number(4) + type(2) + enc(1) + payload
    number = struct.unpack('>I', data[0:4])[0]
    type_ = struct.unpack('>H', data[4:6])[0]
    enc = data[6]
    payload = data[7:]
    if enc == 2:
        payload = rc4(KEY, payload)
    try:
        return number, type_, payload.decode('utf-8')
    except Exception:
        return number, type_, '<binary %d bytes>' % len(payload)

def send_test(name, type_, payload_json, number=1):
    try:
        s = socket.create_connection((HOST, PORT), timeout=8)
        s.settimeout(8)
        s.sendall(frame(number, type_, payload_json))
        # read 4-byte length
        lh = b''
        while len(lh) < 4:
            chunk = s.recv(4 - len(lh))
            if not chunk:
                print('[CLOSED-NO-RESPONSE] %-28s type=%d req=%s' % (name, type_, payload_json))
                s.close(); return
            lh += chunk
        length = struct.unpack('>I', lh)[0]
        body = b''
        while len(body) < length - 4:
            chunk = s.recv(length - 4 - len(body))
            if not chunk:
                break
            body += chunk
        s.close()
        if len(body) < 7:
            print('[SHORT-RESP] %-28s type=%d got %d bytes' % (name, type_, len(body)))
            return
        num, rtype, resp = parse_response(body)
        ok = '"success":true' in resp or '"success": false' in resp
        tag = 'OK' if ok else '??'
        print('[%s] %-28s type=%d -> %s' % (tag, name, type_, resp[:220]))
    except socket.timeout:
        print('[TIMEOUT] %-28s type=%d' % (name, type_))
    except Exception as e:
        print('[ERR] %-28s type=%d %s' % (name, type_, e))

tests = [
    ('recast(71)',        71,  '{"eid":"E9"}'),
    ('clear(146)',        146, '{"eid":"E9"}'),
    ('zhulian-unlock(228)',228,'{"eid":"E9","pos":1}'),
    ('zhulian-gulian(229)',229,'{"opType":"gulian","eid":"E9","pos":1,"prop":"ID003"}'),
    ('zhulian-linked(229)',229,'{"opType":"zhulian","eid":"E9","pos":1,"prop":"ID068"}'),
    ('zhulian-pass(7)',    7,  '{"oriId":"E3","tarId":"E9"}'),
    ('equip-tp(35)',       35, '{"eid":"E9"}'),
    ('equip-tp-pass(61)',  61, '{"fromId":"E9","toId":"E3"}'),
    ('gem-synth(30)',      30, '{"fromTid":"gm0101","toTid":"gm0201","num":1}'),
    ('gem-slot(31)',       31, '{"id":"E9","index":2}'),
    ('gem-mount(32)',      32, '{"id":"E9","index":1,"tid":"gm0701"}'),
    ('gem-unmount(33)',    33, '{"id":"E9","index":1,"tid":"gm0701"}'),
    ('dgem-synth(128)',    128,'{"mainTid":"gm0701","secondTid":"gm0702","newGem":"gms0701","needItemTid":"ID793","num":1}'),
    ('dgem-split(129)',    129,'{"currentTid":"gms0701"}'),
    ('skill-tp(154)',      154,'{"sid":"s24","hid":"HA002"}'),
    ('skill-wash(155)',    155,'{"sid":"s25","itemTid":"ID979","hid":""}'),
]

for name, t, req in tests:
    send_test(name, t, req)
print('done')
