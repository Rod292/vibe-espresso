"""PlatformIO: gives each board its own password for wireless updates.

The password is created on the first build, in ~/.config/espresso-hub/<board>.key, and compiled into the
firmware. Never publish that file or a compiled .bin.
"""
from pathlib import Path
import os
import re
import secrets

Import("env")
root = Path(env.subst("$PROJECT_DIR"))
key = Path.home() / ".config" / "espresso-hub" / (root.name + ".key")
if not key.exists():
    key.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with os.fdopen(os.open(key, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
        f.write(secrets.token_hex(32) + "\n")
    print(f"Created an update password for the {root.name} in {key}")
password = key.read_text().strip()
if not re.fullmatch(r"[a-f0-9]{64}", password):
    raise ValueError(f"Invalid update password in {key}: expected 64 hexadecimal characters")
folder = Path(env.subst("$BUILD_DIR")) / "ota"
folder.mkdir(parents=True, exist_ok=True)
header = folder / "ota_local.h"
content = f'#define OTA_KEY "{password}"\n'
if not header.exists() or header.read_text() != content:
    header.write_text(content)
    header.chmod(0o600)
env.Append(CPPPATH=[str(folder)])
