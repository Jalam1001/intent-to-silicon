#!/bin/bash
# compare.sh REF HOST MODEL.gguf PROMPT N - llama.cpp vs this engine (host build); prints both and a summary
REF="$1"; HOST="$2"; M="$3"; P="$4"; N="$5"; W=$(mktemp -d)
"$REF" "$M" "$P" "$N" $W/ref.f32 2>/dev/null > $W/ref.txt
ids=$(grep ^prompt $W/ref.txt | cut -d' ' -f2- | tr ' ' ',')
"$REF" "$M" "$P" "$N" $W/refb.f32 batch 2>/dev/null > $W/refb.txt
"$HOST" "$M" --ids "$ids" "$N" $W/me.f32 > $W/me.txt 2>$W/me.err
gen=$(grep ^gen $W/ref.txt | cut -d' ' -f2- | tr ' ' ',')
echo "RESULT3 $("$HOST" "$M" --tf "$ids" "$gen")"
echo "ref $(grep ^prompt $W/ref.txt)"; echo "ref $(grep ^gen $W/ref.txt)"; echo "me  $(grep ^gen $W/me.txt)"; echo "refb $(grep ^gen $W/refb.txt)"
python3 -I -c "
import numpy as np
a=np.fromfile('$W/ref.f32',np.float32); b=np.fromfile('$W/me.f32',np.float32)
print('logits after prompt: max abs diff %.5f (range %.2f..%.2f), top-10 same order: %s'%(np.abs(a-b).max(),a.min(),a.max(), list(np.argsort(-a)[:10])==list(np.argsort(-b)[:10])))
r=open('$W/ref.txt').read().split('gen')[1].split(); m=open('$W/me.txt').read().split('gen')[1].split()
k=0
while k<len(r) and k<len(m) and r[k]==m[k]: k+=1
print('RESULT generated tokens identical: %d of %d'%(k,len(r)))
c=np.fromfile('$W/refb.f32',np.float32); rb=open('$W/refb.txt').read().split('gen')[1].split()
k=0
while k<len(r) and k<len(rb) and r[k]==rb[k]: k+=1
print('llama.cpp against itself (prompt batched, 4 threads): logits max abs diff %.5f, tokens identical %d of %d'%(np.abs(a-c).max(),k,len(r)))
print('RESULT2 %d %d'%(k,len(r)))"
cat $W/me.err; rm -rf $W
