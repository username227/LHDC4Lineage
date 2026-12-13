import sys
from pathlib import Path
for d in (Path(sys.argv[1])/'module/profiles').iterdir():
 out=[]
 for i,line in enumerate((d/'edits').read_text().splitlines()):
  off,a,b=line.split(); a=bytes.fromhex(a);b=bytes.fromhex(b);assert len(a)==len(b);name=f'chunk{i:02d}';(d/(name+'.before')).write_bytes(a);(d/(name+'.after')).write_bytes(b);out.append(f'{off} {len(a)} {name}')
 (d/'edits.list').write_text('\n'.join(out)+'\n')
