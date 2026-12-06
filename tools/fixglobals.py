import sys, struct

# Patch modified Lua 5.1 bytecode where GETGLOBAL/SETGLOBAL encode
#   B = global slot id, C = constant index of the name
# back into standard Lua 5.1 form: Bx = constant index.

GETGLOBAL = 5
SETGLOBAL = 7

class Reader:
    def __init__(self, data):
        self.d = data
        self.p = 0
    def u8(self):
        v = self.d[self.p]; self.p += 1; return v
    def i32(self):
        v = struct.unpack_from('<i', self.d, self.p)[0]; self.p += 4; return v
    def raw(self, n):
        v = self.d[self.p:self.p+n]; self.p += n; return v
    def rs(self):
        n = self.i32()
        if n <= 0: return None
        s = self.raw(n)
        return s[:-1].decode('latin-1')

def parse_proto(r, patches):
    r.rs()                        # source
    r.i32(); r.i32()              # linedefined, lastlinedefined
    r.u8(); r.u8(); r.u8(); r.u8()# nups, numparams, is_vararg, maxstacksize
    ncode = r.i32()
    code_off = r.p
    code = r.raw(4*ncode)
    for i in range(ncode):
        ins = struct.unpack_from('<I', code, 4*i)[0]
        op = ins & 0x3F
        if op in (GETGLOBAL, SETGLOBAL):
            a  = (ins >> 6) & 0xFF
            c  = (ins >> 14) & 0x1FF
            new = (op) | (a << 6) | (c << 14)
            patches.append((code_off + 4*i, new))
    nk = r.i32()
    for _ in range(nk):
        t = r.u8()
        if t == 1: r.u8()
        elif t in (2, 3): r.raw(8)
        elif t == 4: r.rs()
        else: raise ValueError('const tag %d' % t)
    np = r.i32()
    for _ in range(np):
        parse_proto(r, patches)
    nl = r.i32(); r.raw(4*nl)
    nlv = r.i32()
    for _ in range(nlv):
        r.rs(); r.i32(); r.i32()
    nuv = r.i32()
    for _ in range(nuv):
        r.rs()

def main(src, dst):
    data = bytearray(open(src, 'rb').read())
    r = Reader(bytes(data))
    assert r.raw(4) == b'\x1bLua', 'not lua'
    r.u8()  # version
    r.u8()  # format
    r.u8()  # endian
    isz, ssz, insz, nsz = r.u8(), r.u8(), r.u8(), r.u8()
    r.u8()  # integral
    patches = []
    parse_proto(r, patches)
    print('protos parsed, patches:', len(patches))
    for off, ins in patches:
        struct.pack_into('<I', data, off, ins)
    open(dst, 'wb').write(data)
    print('wrote', dst)

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
