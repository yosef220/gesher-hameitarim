#!/usr/bin/env python3
# Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
"""בודק את הניסיונות החוזרים של tools/android_all.py מול שרת מקומי.

כל תרחיש מקים שרת HTTP שמחזיר רצף מוגדר של תשובות, וסופר כמה בקשות הגיעו וכמה
זמן הקוד ביקש להמתין (ההמתנה מוחלפת בפונקציה שרק רושמת, כך שהבדיקה לא ישנה).
הנתיב המלא (`jar`) נבדק עם URL ו-SHA-256 מוחלפים, מול קובץ קטן.
"""
import hashlib
import http.client
import os
from pathlib import Path
import sys
import tempfile
import threading
import urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, str(Path(__file__).resolve().parent))
import android_all  # noqa: E402

BODY = bytes(range(256)) * 64  # 16 KiB


class Script:
    """רצף התשובות של השרת: ('status', code, headers) או ('cut',) לגוף שנקטע, ואז 200."""

    def __init__(self, steps):
        self.steps = list(steps)
        self.requests = 0
        self.lock = threading.Lock()

    def next(self):
        with self.lock:
            self.requests += 1
            return self.steps.pop(0) if self.steps else ('ok',)


def serve(script):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            step = script.next()
            if step[0] == 'status':
                self.send_response(step[1])
                for key, value in step[2].items():
                    self.send_header(key, value)
                self.send_header('Content-Length', '0')
                self.end_headers()
            elif step[0] == 'cut':
                self.send_response(200)
                self.send_header('Content-Length', str(len(BODY)))
                self.end_headers()
                self.wfile.write(BODY[:100])
                self.wfile.flush()
                self.close_connection = True  # הגוף נקטע לפני Content-Length
            else:
                self.send_response(200)
                self.send_header('Content-Length', str(len(BODY)))
                self.end_headers()
                self.wfile.write(BODY)

        def log_message(self, *args):
            pass

    server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, f'http://127.0.0.1:{server.server_port}/android-all.jar'


failures = 0


def check(condition, message):
    global failures
    if condition:
        print('PASS', message)
    else:
        failures += 1
        print('FAIL', message)


def scenario(name, steps, attempts=android_all.ATTEMPTS):
    """מריץ _download מול הרצף ומחזיר (הצלחה, חריגה, בקשות, המתנות, הקובץ)."""
    script = Script(steps)
    server, url = serve(script)
    waits = []
    with tempfile.TemporaryDirectory() as directory:
        target = Path(directory) / 'out.part'
        error = None
        try:
            android_all._download(url, target, attempts=attempts, sleep=waits.append)
        except Exception as caught:  # noqa: BLE001 - נבדק לפי הסוג
            error = caught
        data = target.read_bytes() if target.exists() and error is None else None
    server.shutdown()
    return error, script.requests, waits, data


def main():
    stderr = sys.stderr
    sys.stderr = open(os.devnull, 'w')  # הודעות ההמתנה של הקוד לא נחוצות בפלט הבדיקה
    try:
        error, requests, waits, data = scenario('429 עם Retry-After', [
            ('status', 429, {'Retry-After': '3'}), ('status', 429, {'Retry-After': '3'})])
        check(error is None and data == BODY and requests == 3 and waits == [3, 3],
              f'429 עם Retry-After: 3 שניות פעמיים, ואז הצלחה ({requests} בקשות, המתנות {waits})')

        error, requests, waits, data = scenario('503 בלי Retry-After', [('status', 503, {})])
        check(error is None and data == BODY and requests == 2 and waits == [2],
              f'503 בלי Retry-After: המתנה מעריכית של 2 שניות, ואז הצלחה (המתנות {waits})')

        error, requests, waits, data = scenario('המתנה מעריכית', [
            ('status', 502, {}), ('status', 502, {}), ('status', 502, {})])
        check(error is None and waits == [2, 4, 8],
              f'כשלים רצופים: 2, 4, 8 שניות (המתנות {waits})')

        error, requests, waits, data = scenario('Retry-After ענק', [
            ('status', 429, {'Retry-After': '99999'})])
        check(error is None and waits == [android_all.MAX_WAIT],
              f'Retry-After גדול מדי נחתך ל-{android_all.MAX_WAIT} שניות (המתנות {waits})')

        error, requests, waits, data = scenario('Retry-After כתאריך', [
            ('status', 429, {'Retry-After': 'Wed, 21 Oct 2026 07:28:00 GMT'})])
        check(error is None and waits == [2],
              f'Retry-After בפורמט תאריך אינו נתמך, וחוזרים להמתנה מעריכית (המתנות {waits})')

        error, requests, waits, data = scenario('404', [('status', 404, {})])
        check(isinstance(error, urllib.error.HTTPError) and error.code == 404
              and requests == 1 and waits == [],
              f'404 נכשל מיד, בלי ניסיון חוזר ובלי המתנה ({requests} בקשה)')

        error, requests, waits, data = scenario('403', [('status', 403, {})])
        check(isinstance(error, urllib.error.HTTPError) and error.code == 403
              and requests == 1 and waits == [],
              f'403 נכשל מיד ({requests} בקשה)')

        error, requests, waits, data = scenario('כשל קבוע', [('status', 429, {})] * 10)
        check(isinstance(error, urllib.error.HTTPError) and error.code == 429
              and requests == android_all.ATTEMPTS and len(waits) == android_all.ATTEMPTS - 1,
              f'429 קבוע: נכשל אחרי {requests} בקשות ו-{len(waits)} המתנות, והחריגה נשמרת')

        error, requests, waits, data = scenario('גוף שנקטע', [('cut',)])
        check(error is None and data == BODY and requests == 2 and waits == [2],
              f'גוף שנקטע לפני Content-Length: ניסיון חוזר ומוריד את הקובץ השלם ({requests} בקשות)')

        # הנתיב המלא: אימות ה-SHA-256 אחרי ניסיונות חוזרים, ושהוא עדיין תופס קובץ שגוי.
        script = Script([('status', 429, {'Retry-After': '0'})])
        server, url = serve(script)
        saved = (android_all.URL, android_all.SHA256, android_all._download)
        try:
            with tempfile.TemporaryDirectory() as directory:
                os.environ['GESHER_ANDROID_ALL_CACHE'] = directory
                android_all.URL = url
                android_all.SHA256 = hashlib.sha256(BODY).hexdigest()
                real = saved[2]
                android_all._download = lambda u, p, **k: real(u, p, sleep=lambda s: None)
                path = android_all.jar()
                check(path.read_bytes() == BODY and script.requests == 2,
                      f'jar(): הורדה אחרי 429 ואימות SHA-256 תקין ({script.requests} בקשות)')
                before = script.requests
                android_all.jar()
                check(script.requests == before, 'jar(): הפעם השנייה משתמשת במטמון ולא פונה לשרת')

            with tempfile.TemporaryDirectory() as directory:
                os.environ['GESHER_ANDROID_ALL_CACHE'] = directory
                android_all.SHA256 = '0' * 64
                try:
                    android_all.jar()
                    mismatch = False
                except SystemExit as exit_:
                    mismatch = 'SHA-256 mismatch' in str(exit_)
                check(mismatch and not list(Path(directory).glob('*.jar')),
                      'jar(): קובץ עם סכום שגוי נדחה ולא נשמר במטמון')
        finally:
            android_all.URL, android_all.SHA256, android_all._download = saved
            os.environ.pop('GESHER_ANDROID_ALL_CACHE', None)
            server.shutdown()
    finally:
        sys.stderr.close()
        sys.stderr = stderr
    print(f'{failures} כשלים')
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
