#!/usr/bin/env python3
"""gguf_tool.py - small GGUF reader/writer for the v0.7 chat tests (standard library only).

  gguf_tool.py info FILE                       list metadata (short) and tensor types
  gguf_tool.py fake VOCAB.gguf OUT.gguf SHAPE  write a stand-in model: tokenizer copied
                                               from VOCAB.gguf, random Q8_0 weights of the
                                               exact shape of SHAPE (qwen2.5-0.5b, qwen3-0.6b, tiny)
"""
import array, math, random, statistics, struct, sys

T_F32, T_F16, T_Q8_0 = 0, 1, 8
SIZES = {0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8}
FMT = {0: '<B', 1: '<b', 2: '<H', 3: '<h', 4: '<I', 5: '<i', 6: '<f', 7: '<?', 10: '<Q', 11: '<q', 12: '<d'}


class R:
    def __init__(s, b): s.b, s.o = b, 0
    def u(s, f):
        v = struct.unpack_from(f, s.b, s.o)[0]; s.o += struct.calcsize(f); return v
    def str(s):
        n = s.u('<Q'); v = s.b[s.o:s.o + n]; s.o += n; return v
    def val(s, t):
        if t == 8: return s.str()
        if t == 9:
            et = s.u('<I'); n = s.u('<Q')
            if et == 8: return (et, [s.str() for _ in range(n)])
            a = list(struct.unpack_from('<%d%s' % (n, FMT[et][1:]), s.b, s.o)); s.o += n * SIZES[et]
            return (et, a)
        return s.u(FMT[t])


def read(path):
    b = open(path, 'rb').read()
    r = R(b); assert r.b[:4] == b'GGUF'; r.o = 4
    ver = r.u('<I'); nt = r.u('<Q'); nkv = r.u('<Q')
    kv = []
    for _ in range(nkv):
        k = r.str().decode(); t = r.u('<I'); kv.append((k, t, r.val(t)))
    ts = []
    for _ in range(nt):
        name = r.str().decode(); nd = r.u('<I'); ne = [r.u('<Q') for _ in range(nd)]; t = r.u('<I'); off = r.u('<Q')
        ts.append((name, ne, t, off))
    return ver, kv, ts


def w_str(f, s):
    if isinstance(s, str): s = s.encode()
    f.write(struct.pack('<Q', len(s))); f.write(s)


def w_val(f, t, v):
    if t == 8: w_str(f, v); return
    if t == 9:
        et, a = v; f.write(struct.pack('<IQ', et, len(a)))
        if et == 8:
            for x in a: w_str(f, x)
        else: f.write(struct.pack('<%d%s' % (len(a), FMT[et][1:]), *a))
        return
    f.write(struct.pack(FMT[t], v))


SHAPES = {  # n_layer, dim, ffn, n_head, n_kv, head_dim, qkv_bias, qk_norm, arch, rope_base
    'qwen2.5-0.5b': (24, 896, 4864, 14, 2, 64, True, False, 'qwen2', 1000000.0),
    'qwen3-0.6b': (28, 1024, 3072, 16, 8, 128, False, True, 'qwen3', 1000000.0),
    'tiny-qwen3': (2, 64, 128, 4, 2, 32, False, True, 'qwen3', 1000000.0),
    'tiny': (2, 64, 128, 4, 2, 16, True, False, 'qwen2', 1000000.0),
}


# a random byte -> an int8 that is roughly normal with standard deviation 40 (inverse CDF table)
_NORM = bytes((max(-127, min(127, round(40 * statistics.NormalDist().inv_cdf((i + 0.5) / 256)))) & 0xFF) for i in range(256))


def q8_rows(rng, rows, cols, std):
    nb = rows * cols // 32
    q = rng.randbytes(nb * 32).translate(_NORM)
    d = struct.pack('<%de' % nb, *(std / 40 * rng.uniform(0.5, 1.5) for _ in range(nb)))
    out = bytearray(nb * 34)
    for i in range(nb):
        out[i * 34:i * 34 + 2] = d[i * 2:i * 2 + 2]; out[i * 34 + 2:i * 34 + 34] = q[i * 32:i * 32 + 32]
    return bytes(out)


def f32s(xs):
    return struct.pack('<%df' % len(xs), *xs)


def fake(vocab_path, out, shape, q4k=False, rename_im=False, tokmodel=None, name=None):
    """q4k: first attention weight marked Q4_K (type 12); rename_im: no <|im_start|> token;
    tokmodel: replace tokenizer.ggml.model"""
    _, kv, _ = read(vocab_path)
    if rename_im:
        kv = [(k, t, (v[0], [b'<|not_im_start|>' if x == b'<|im_start|>' else x for x in v[1]]) if k == 'tokenizer.ggml.tokens' else v) for k, t, v in kv]
    if tokmodel:
        kv = [(k, t, tokmodel.encode() if k == 'tokenizer.ggml.model' else v) for k, t, v in kv]
    nl, dim, ffn, nh, nkv, hd, bias, qkn, arch, rb = SHAPES[shape]
    vocab = len([v for k, t, v in kv if k == 'tokenizer.ggml.tokens'][0][1])
    rng = random.Random(1)
    meta = [('general.architecture', 8, arch), ('general.name', 8, name or ('stand-in ' + shape + ' (random weights)')),
            ('general.alignment', 4, 32),
            (arch + '.block_count', 4, nl), (arch + '.embedding_length', 4, dim), (arch + '.feed_forward_length', 4, ffn),
            (arch + '.attention.head_count', 4, nh), (arch + '.attention.head_count_kv', 4, nkv),
            (arch + '.attention.key_length', 4, hd), (arch + '.attention.value_length', 4, hd),
            (arch + '.attention.layer_norm_rms_epsilon', 6, 1e-6), (arch + '.rope.freq_base', 6, rb),
            (arch + '.context_length', 4, 32768)]
    meta += [(k, t, v) for k, t, v in kv if k.startswith('tokenizer.')]
    tens = []  # name, ne, type, bytes

    def mat(name, cols, rows, std=0.02):
        b = q8_rows(rng, rows, cols, std)
        if q4k and name == 'blk.0.attn_q.weight':   # Q4_K rows: 144 bytes per 256 values
            tens.append((name, [cols, rows], 12, bytes(rows * (cols // 256 or 1) * 144))); return
        tens.append((name, [cols, rows], T_Q8_0, b))

    def vec(name, n, val): tens.append((name, [n], T_F32, f32s([val * rng.uniform(0.7, 1.3) for _ in range(n)])))
    mat('token_embd.weight', dim, vocab, 0.05)
    vec('output_norm.weight', dim, 1.0)
    for l in range(nl):
        p = 'blk.%d.' % l
        vec(p + 'attn_norm.weight', dim, 1.0); vec(p + 'ffn_norm.weight', dim, 1.0)
        mat(p + 'attn_q.weight', dim, nh * hd); mat(p + 'attn_k.weight', dim, nkv * hd); mat(p + 'attn_v.weight', dim, nkv * hd)
        if bias:
            tens.append((p + 'attn_q.bias', [nh * hd], T_F32, f32s([rng.gauss(0, 0.1) for _ in range(nh * hd)])))
            tens.append((p + 'attn_k.bias', [nkv * hd], T_F32, f32s([rng.gauss(0, 0.1) for _ in range(nkv * hd)])))
            tens.append((p + 'attn_v.bias', [nkv * hd], T_F32, f32s([rng.gauss(0, 0.1) for _ in range(nkv * hd)])))
        if qkn:
            vec(p + 'attn_q_norm.weight', hd, 1.0); vec(p + 'attn_k_norm.weight', hd, 1.0)
        mat(p + 'attn_output.weight', nh * hd, dim)
        mat(p + 'ffn_gate.weight', dim, ffn); mat(p + 'ffn_up.weight', dim, ffn); mat(p + 'ffn_down.weight', ffn, dim)
    with open(out, 'wb') as f:
        f.write(b'GGUF'); f.write(struct.pack('<IQQ', 3, len(tens), len(meta)))
        for k, t, v in meta:
            w_str(f, k); f.write(struct.pack('<I', t)); w_val(f, t, v)
        off = 0; offs = []
        for name, ne, t, b in tens:
            off = (off + 31) & ~31; offs.append(off); off += len(b)
        for (name, ne, t, b), o in zip(tens, offs):
            w_str(f, name); f.write(struct.pack('<I', len(ne))); f.write(struct.pack('<%dQ' % len(ne), *ne)); f.write(struct.pack('<IQ', t, o))
        pad = (-f.tell()) % 32; f.write(b'\0' * pad); base = f.tell()
        for (name, ne, t, b), o in zip(tens, offs):
            f.write(b'\0' * (base + o - f.tell())); f.write(b)
    print(out, 'tensors', len(tens))


def info(path):
    ver, kv, ts = read(path)
    print('GGUF v%d, %d keys, %d tensors' % (ver, len(kv), len(ts)))
    for k, t, v in kv:
        if t == 9: print(' ', k, '[array of %d]' % len(v[1]))
        elif t == 8: print(' ', k, '=', v[:120].decode('utf-8', 'replace').replace('\n', '\\n'))
        else: print(' ', k, '=', v)
    types = {}
    for name, ne, t, off in ts: types.setdefault(t, []).append(name)
    for t, names in sorted(types.items()): print('  type %d: %d tensors, e.g. %s' % (t, len(names), names[:3]))
    params = sum(math.prod(ne) for _, ne, _, _ in ts)
    print('  parameters', params)


if __name__ == '__main__':
    if sys.argv[1] == 'info': info(sys.argv[2])
    elif sys.argv[1] == 'fake': fake(sys.argv[2], sys.argv[3], sys.argv[4])
