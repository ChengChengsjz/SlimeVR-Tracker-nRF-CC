import re, sys

def parse_array(path, name, symbolic=False):
    txt = open(path, encoding='utf-8').read()
    m = re.search(r'const [^;{]*?\b' + name + r'\s*\[\s*\]\s*=\s*\{(.*?)\};', txt, re.S)
    if not m:
        raise SystemExit("array not found: " + name + " in " + path)
    body = re.sub(r'//[^\n]*', '', m.group(1))
    vals = []
    for tok in body.replace('\n', ' ').split(','):
        tok = tok.strip()
        if tok:
            vals.append(tok if symbolic else int(tok, 0))
    return vals

def simulate(path, count):
    addr = parse_array(path, 'i2c_dev_mag_addr')
    reg  = parse_array(path, 'i2c_dev_mag_reg')
    ids  = parse_array(path, 'i2c_dev_mag_id')
    devs = parse_array(path, 'i2c_dev_mag', symbolic=True)
    print("==", path)
    print(f"   addr={len(addr)} reg={len(reg)} id={len(ids)} devs={len(devs)} count={count}")
    ai = ri = ii = fid = 0
    for g in range(count):
        if ai >= len(addr) or ri >= len(reg) or ii >= len(ids):
            print(f"   !! group {g}: OOB start ai={ai} ri={ri} ii={ii}")
            return
        ac, rc, ic = addr[ai], reg[ri], ids[ii]
        ai += 1; ri += 1; ii += 1
        addrs = addr[ai:ai+ac]
        regs = reg[ri:ri+rc]
        print(f"   group {g}: addrs={[hex(a) for a in addrs]} regs={[hex(r) for r in regs]} id_first_count={ic}")
        id_cnt = ic; id_ind = ii; fnd = fid
        for a in addrs:
            for k in range(rc):
                sel = ids[id_ind:id_ind+id_cnt]
                used = devs[fnd:fnd+id_cnt]
                print(f"       addr {hex(a)} reg {hex(regs[k]) if k < len(regs) else '??'}: ids={[hex(x) for x in sel]} -> devs[{fnd}:{fnd+id_cnt}]={used}")
                id_ind += id_cnt; fnd += id_cnt
                if id_ind >= len(ids):
                    print("       !! id index OOB inside group")
                    return
                id_cnt = ids[id_ind]; id_ind += 1
        ai += ac; ri += rc; ii += ic; fid += ic
        for j in range(1, rc):
            ic = ids[ii]; ii += 1; ii += ic; fid += ic
        print(f"       end: ai={ai} ri={ri} ii={ii} fid={fid}")
    print(f"   final fid={fid} (devs len {len(devs)}), ii={ii} (id len {len(ids)})")

simulate(sys.argv[1], int(sys.argv[2]))