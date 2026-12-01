#!/usr/bin/env python3
# Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
"""חוזי המארח של WallpaperService (wallpaper: מכשיר בלי טפט של אנדרואיד).

מקמפל את app/java/com/gesher/server/WallpaperService.java ללא שינוי עם
`javac -Xlint:all,-classfile -Werror` מול המחלקות של android-16 (Robolectric android-all,
tools/android_all.py), ומריץ את tests/wallpaper/WallpaperContracts.java.in על JDK 21.
אין צורך ב-stand-in של מתודות native: IWallpaperManager ו-Default הם Java טהור.

--source-ref REF מקמפל את המחלקה מ-REF במקום מהעץ: על ענף שאין בו את השירות הבדיקה חייבת
להיכשל (בקרה שלילית).
"""
from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import android_all  # noqa: E402

PRODUCTION = 'app/java/com/gesher/server/WallpaperService.java'
CONTRACTS = ROOT / 'tests/wallpaper/WallpaperContracts.java.in'


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--java-home', type=Path, default=os.environ.get('JAVA_HOME'))
    parser.add_argument('--android-all', type=Path, help='a local android-all jar (verified)')
    parser.add_argument('--source-ref', help='git ref to take the production class from')
    args = parser.parse_args()
    bin_dir = (args.java_home / 'bin') if args.java_home else None
    javac = str(bin_dir / 'javac') if bin_dir else 'javac'
    java = str(bin_dir / 'java') if bin_dir else 'java'
    jar = android_all.jar(args.android_all)
    with tempfile.TemporaryDirectory(prefix='gesher-wallpaper-') as temporary:
        work = Path(temporary)
        src = work / 'src/com/gesher/server'
        src.mkdir(parents=True)
        if args.source_ref:
            shown = subprocess.run(['git', 'show', f'{args.source_ref}:{PRODUCTION}'], cwd=ROOT,
                                   capture_output=True)
            if shown.returncode != 0:
                print(f'FAIL: {PRODUCTION} does not exist at {args.source_ref}', flush=True)
                return 1
            production = shown.stdout
        else:
            production = (ROOT / PRODUCTION).read_bytes()
        print(f'{PRODUCTION} SHA256 {hashlib.sha256(production).hexdigest()}', flush=True)
        (src / 'WallpaperService.java').write_bytes(production)
        (src / 'WallpaperContracts.java').write_bytes(CONTRACTS.read_bytes())
        classes = work / 'classes'
        compiled = subprocess.run([javac, '-Xlint:all,-classfile', '-Werror', '-encoding', 'UTF-8',
                                   '-cp', str(jar), '-d', str(classes),
                                   str(src / 'WallpaperService.java'),
                                   str(src / 'WallpaperContracts.java')])
        if compiled.returncode != 0:
            print('FAIL: compilation', flush=True)
            return 1
        ran = subprocess.run([java, '-Xmx256m', '-cp', os.pathsep.join([str(classes), str(jar)]),
                              'com.gesher.server.WallpaperContracts'])
        if ran.returncode != 0:
            print('FAIL: contracts', flush=True)
            return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
