# Copyright (C) 2026 The Gesher Authors
# SPDX-License-Identifier: Apache-2.0
"""Robolectric's android-all 16 jar from Maven Central, pinned by SHA-256.

Host contracts compile unchanged production classes against AOSP's own
android.content/android.net value classes (Intent, IntentFilter, Uri, Bundle,
ResolveInfo, ...) from this jar: android-16 framework bytecode, run on JDK 21.
Only pure-Java classes are usable; anything reaching a native method is not.
"""
from __future__ import annotations

import hashlib
import http.client
import os
from pathlib import Path
import sys
import time
import urllib.error
import urllib.request

VERSION = '16-robolectric-13921718'
URL = ('https://repo1.maven.org/maven2/org/robolectric/android-all/' + VERSION
       + '/android-all-' + VERSION + '.jar')
SHA256 = '8b74a0a137330658d2f33f0dc715d42734f74ba8b2d7014fc2e95aa40d3f682d'

# שרתים ציבוריים מגבילים קצב או נופלים לרגע (429 ו-5xx), ובלי ניסיון חוזר בקשה אחת
# כזאת הפילה את בדיקת ה-CI (HTTP 429 מ-Maven Central, 28-29.11.2026). הניסיונות
# החוזרים לא משנים מה נבדק: אימות ה-SHA-256 שאחרי ההורדה נשאר כמו שהיה.
ATTEMPTS = 5
RETRY_STATUS = frozenset({429, 500, 502, 503, 504})
MAX_WAIT = 60


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def _wait_seconds(attempt: int, error: BaseException) -> int:
    """Retry-After של השרת (בשניות, עד MAX_WAIT) אם יש, ואחרת 2, 4, 8, 16."""
    if isinstance(error, urllib.error.HTTPError):
        value = error.headers.get('Retry-After') if error.headers else None
        if value is not None and value.strip().isdigit():
            return min(int(value), MAX_WAIT)
    return min(2 ** attempt, MAX_WAIT)


def _download(url: str, partial: Path, attempts: int = ATTEMPTS, sleep=time.sleep) -> None:
    """מוריד ל-`partial`; ינסה שוב רק על כשל זמני. 404, 403 וכדומה נכשלים מיד."""
    for attempt in range(1, attempts + 1):
        try:
            with urllib.request.urlopen(url, timeout=300) as response, partial.open('wb') as out:
                written = 0
                while True:
                    block = response.read(1 << 20)
                    if not block:
                        break
                    out.write(block)
                    written += len(block)
                # read(amt) של urllib מחזיר בשקט את מה שהגיע כשהחיבור נקטע באמצע הגוף. בלי
                # הבדיקה הזאת הקובץ החתוך נשמר, ונכשל באימות ה-SHA-256 בלי ניסיון חוזר.
                expected = response.headers.get('Content-Length')
                if expected is not None and expected.isdigit() and written != int(expected):
                    raise http.client.IncompleteRead(b'', int(expected) - written)
            return
        except urllib.error.HTTPError as error:
            if error.code not in RETRY_STATUS or attempt == attempts:
                raise
            reason = f'HTTP {error.code}'
            wait = _wait_seconds(attempt, error)
        except (urllib.error.URLError, TimeoutError, ConnectionError,
                http.client.IncompleteRead) as error:
            if attempt == attempts:
                raise
            reason = type(error).__name__
            wait = _wait_seconds(attempt, error)
        print(f'{url}: ניסיון {attempt} מתוך {attempts} נכשל ({reason}); ממתין {wait} שניות',
              file=sys.stderr, flush=True)
        sleep(wait)


def jar(explicit: Path | None = None) -> Path:
    """The verified jar: `explicit`, else the cache, else a fresh download."""
    if explicit is not None:
        if _sha256(explicit) != SHA256:
            raise SystemExit(f'{explicit}: SHA-256 is not android-all {VERSION}')
        return explicit
    cache = Path(os.environ.get('GESHER_ANDROID_ALL_CACHE',
                                Path.home() / '.cache' / 'gesher'))
    path = cache / ('android-all-' + VERSION + '.jar')
    if path.exists() and _sha256(path) == SHA256:
        return path
    cache.mkdir(parents=True, exist_ok=True)
    partial = path.with_suffix('.part')
    _download(URL, partial)
    if _sha256(partial) != SHA256:
        partial.unlink()
        raise SystemExit(f'{URL}: SHA-256 mismatch')
    partial.replace(path)
    return path
