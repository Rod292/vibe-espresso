"""Rebuilds the hub's data partition from a backup made in the app, for a replacement M5Dial.

Usage: python3 tools/restore_hub.py Cafe-YYYY-MM-DD.json new-folder
Works offline and connects to no device. Only for the default_8MB.csv partition table.
"""
import base64
import json
from pathlib import Path
import subprocess
import sys


def restore(archive, output):
    backup = json.loads(archive.read_bytes())
    if backup.get('format') != 1:
        raise ValueError('Unknown backup format')
    state, journal = [json.loads(base64.b64decode(backup[k], validate=True)) for k in ('state','journal')]
    if state.get('storage_error') or not isinstance(journal, list) or not all(isinstance(s.get('t'), int) for s in journal):
        raise ValueError('Invalid log or storage')
    bags = state['cafes'] + (state.get('archived') or [])
    ids = {b['id'] for b in bags}
    if len(ids) != len(bags) or any(type(i) is not int or i <= 0 for i in ids):
        raise ValueError('Invalid bag identifiers')
    active = (state.get('coffee') or {}).get('id', 0)
    if active and active not in ids:
        raise ValueError('The current bag is missing')
    for b in bags:
        for key in ('roast_days','good_days','sensitivity','sensitivity_n'):
            b.pop(key, None)
    highest = max([0,*ids,*[s.get('c') or 0 for s in journal]])
    store = dict(cafes=bags, active=active, lang=state['lang'], threshold=state['threshold'], next=highest+1)
    output.mkdir(exist_ok=False)
    data = output/'data'
    data.mkdir()
    def encode(item):
        return json.dumps(item,ensure_ascii=False,separators=(',',':'),allow_nan=False)
    (data/'store.json').write_text(encode(store))
    (data/'shots.jsonl').write_text(''.join(encode(s)+'\n' for s in journal))
    binary = Path.home()/'.platformio/packages/tool-mklittlefs/mklittlefs'
    image = output/'littlefs.bin'
    args = [binary,'-b','4096','-p','256','-s',str(0x180000)]
    subprocess.run([*args,'-c',data,image],check=True)
    check = output/'verified'
    check.mkdir()
    subprocess.run([*args,'-u',check,image],check=True)
    if not all(f.read_bytes()==(check/f.name).read_bytes() for f in data.iterdir()):
        raise IOError('The LittleFS image reads back differently')
    print(len(bags),'bags and',len(journal),'log entries read back. Local image only.')


if __name__ == '__main__':
    restore(Path(sys.argv[1]),Path(sys.argv[2]))
