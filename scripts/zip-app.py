#!/usr/bin/env python3
"""Package signed App bytes with Unicode names and Unix modes, without host metadata."""
from pathlib import Path
import os
import sys
import time
import zipfile

app, output = map(Path, sys.argv[1:3])
assert app.is_dir() and app.suffix == '.app'
with zipfile.ZipFile(output, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
    for path in sorted([app] + list(app.rglob('*'))):
        name = path.relative_to(app.parent).as_posix()
        info = zipfile.ZipInfo(name + ('/' if path.is_dir() and not path.is_symlink() else ''))
        info.create_system = 3
        info.external_attr = path.lstat().st_mode << 16
        info.date_time = time.localtime(max(315532800, path.lstat().st_mtime))[:6]
        info.compress_type = zipfile.ZIP_DEFLATED
        if path.is_symlink():
            archive.writestr(info, os.readlink(path).encode())
        elif path.is_dir():
            archive.writestr(info, b'')
        else:
            archive.writestr(info, path.read_bytes())
