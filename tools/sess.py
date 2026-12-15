
import socket, struct, json, sys, io
KEY=b'd30c2c41b808ab97'
def rc4(k,d):
    S=list(range(256)); j=0
    for i in range(256):
        j=(j+S[i]+k[i%len(k)])&0xFF; S[i],S[j]=S[j],S[i]
    i=j=0; o=bytearray(len(d))
    for n in range(len(d)):
        i=(i+1)&0xFF; j=(j+S[i])&0xFF; S[i],S[j]=S[j],S[i]
        o[n]=d[n]^S[(S[i]+S[j])&0xFF]
    return bytes(o)
class Sess:
    def __init__(self):
        self.s = socket.create_connection(('127.0.0.1',8081), timeout=90)
        self.s.settimeout(90); self.n = 0
    def call(self, t, body='{}'):
        self.n += 1
        p = rc4(KEY, body.encode())
        self.s.sendall(struct.pack('>IIHB', 11+len(p), self.n, t, 2) + p)
        lh = b''
        while len(lh) < 4:
            c = self.s.recv(4-len(lh))
            if not c: return None
            lh += c
        L = struct.unpack('>I', lh)[0]; r = b''
        while len(r) < L-4:
            c = self.s.recv(L-4-len(r))
            if not c: break
            r += c
        return rc4(KEY, r[7:]).decode('utf-8','replace')
    def close(self):
        try: self.s.close()
        except: pass

FIELDS = ("level","tpLevel","hp","ap","mp","dex","dp","hr","dr","chr","crr","cm",
          "houjia","hard","jianding","huti","zhansha","podan","lianji","xixue","random","skill_add_ap","value")
HEROES = {8: ["HA356","HA355","HA354"], 2: ["HA352"]}

def grab():
    res = {}
    for z, tids in HEROES.items():
        s = Sess()
        s.call(1121, json.dumps({"platform":"android","zone":z,"id":"10001","isGuest":False,"deviceId":"e910bd8e74697ff2"}, ensure_ascii=False))
        o = json.loads(s.call(51, '{"clientTime":1}'))
        s.close()
        hs = o.get('heroes') or {}
        items = hs if isinstance(hs, dict) else {h.get('id'):h for h in hs}
        for t in tids:
            h = items.get(t)
            if h: res[t] = {k: h.get(k) for k in FIELDS}
    return res

if __name__ == "__main__":
    tag = sys.argv[1]
    r = grab()
    json.dump(r, io.open(r"C:\Users\brianlee\AI\wuxia-q-main\notes\real_%s.json" % tag, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print("saved", tag, {k: (v.get("hp"), v.get("ap")) for k, v in r.items()})
