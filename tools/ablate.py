import io, json, os, shutil, socket, struct, time, copy
ROOT = r"C:\Users\brianlee\AI\wuxia-q-main"
Z2 = os.path.join(ROOT,"server","state.z2.json")
KEY=b'd30c2c41b808ab97'
TID="HA052"

def rc4(k,d):
    S=list(range(256)); j=0
    for i in range(256):
        j=(j+S[i]+k[i%len(k)])&0xFF; S[i],S[j]=S[j],S[i]
    i=j=0; o=bytearray(len(d))
    for n in range(len(d)):
        i=(i+1)&0xFF; j=(j+S[i])&0xFF; S[i],S[j]=S[j],S[i]
        o[n]=d[n]^S[(S[i]+S[j])&0xFF]
    return bytes(o)

def read_hero():
    s=socket.create_connection(('127.0.0.1',8081),timeout=60); s.settimeout(180)
    def send(t, body='{}'):
        p=rc4(KEY, body.encode())
        s.sendall(struct.pack('>IIHB',11+len(p),1,t,2)+p)
        lh=b''
        while len(lh)<4:
            c=s.recv(4-len(lh))
            if not c: return None
            lh+=c
        L=struct.unpack('>I',lh)[0]; r=b''
        while len(r)<L-4:
            c=s.recv(L-4-len(r))
            if not c: break
            r+=c
        return rc4(KEY, r[7:]).decode('utf-8','replace')
    send(1,'{"platform":"android","market":"","sdk":"quick","ip":"127.0.0.1","texSize":"normal","version":"","clientTime":1}')
    send(1121, json.dumps({"platform":"android","zone":2,"id":"10001","isGuest":False,"deviceId":"ab","token":"t"}))
    o=json.loads(send(51,'{"clientTime":1}'))
    s.close()
    return (o.get("heroes") or {}).get(TID) or {}, o

orig = io.open(Z2, encoding="utf-8").read()
bak = os.path.join(ROOT,"notes","state.z2.before-ablate.json")
io.open(bak,"w",encoding="utf-8").write(orig)

def apply(mut):
    st = json.loads(orig)
    mut(st)
    io.open(Z2,"w",encoding="utf-8",newline="").write(json.dumps(st, ensure_ascii=False, separators=(",",":")))
    time.sleep(0.4)
    return read_hero()[0]

def show(label, h):
    print("%-16s hp=%-8s ap=%-7s mp=%-7s dex=%-7s dp=%-7s | hr=%s dr=%s chr=%s crr=%s cm=%s" % (
        label, h.get("hp"), h.get("ap"), h.get("mp"), h.get("dex"), h.get("dp"),
        h.get("hr"), h.get("dr"), h.get("chr"), h.get("crr"), h.get("cm")))

base = apply(lambda st: None)
show("基线", base)

def m_equip(st):
    for e in st.get("equips") or []:
        if e and str(e.get("hid"))==TID: e["hid"]=""
show("去掉装备", apply(m_equip))

def m_jl(st): st.setdefault("jl",{})[TID]=[]
show("去掉经脉", apply(m_jl))

def m_jlb(st): st.setdefault("jlb",{})[TID]=[]
show("去掉特殊穴位", apply(m_jlb))

def m_rd(st):
    d=st.get("rd") or {}; d.pop(TID,None); st["rd"]=d
show("去掉内修", apply(m_rd))

def m_aw(st):
    d=st.get("aw") or {}; d.pop(TID,None); st["aw"]=d
show("去掉觉醒", apply(m_aw))

def m_ss(st):
    st["ss"]=[x for x in (st.get("ss") or []) if not (x and str(x.get("hid"))==TID)]
show("去掉魂石", apply(m_ss))

def m_xst(st):
    d=st.get("xst") or {}; d.pop(TID,None); st["xst"]=d
show("去掉修炼", apply(m_xst))

def m_xn(st):
    st["curXn"]="" ; st["xneq"]=[]
show("去掉侠女", apply(m_xn))

def m_ch(st): st["ch"]={}
show("去掉称号", apply(m_ch))

def m_gems(st): st["gems"]={}
show("去掉宝石", apply(m_gems))

io.open(Z2,"w",encoding="utf-8").write(orig)
print("\n已还原 state.z2.json（备份: %s）" % os.path.basename(bak))