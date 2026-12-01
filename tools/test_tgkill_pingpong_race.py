#!/usr/bin/env python3
# Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
"""בודק ב-Linux את תרחיש ה-ping-pong של tests/native/bionic_tgkill_contracts.h.

הבדיקה האמיתית רצה ב-CI על Windows דרך ה-shim. היא נכשלה לפעמים ב-windows-2025
כשהחוטים סיימו את כל הסבבים לפני שהשולח שלח אות ראשון (שלוש הבדיקות בלוג: כשל, תקין,
כשל). כאן אותו קובץ כותרת מקומפל כמו שהוא מול glibc (עם `pthread_gettid_np` מוחלף
בפונקציה ריקה, ובדיקה אחת אחרת בקובץ לכן נכשלת: היא לא נבדקת כאן), והשולח מאחר
בכוונה לשלוח את האות הראשון, כדי לוודא שהתרחיש עובר בלי קשר למהירות.

מה זה לא מוכיח: שהכשל ב-Windows נבע מאיחור כזה. הוא רק מראה שאיחור כזה מייצר את אותו
דפוס כשל בגרסה הישנה, ושהגרסה הנוכחית עוברת אותו.
"""
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
HEADER_DIR = ROOT / 'tests' / 'native'

HARNESS = r'''
#define _GNU_SOURCE
#include <sys/syscall.h>
#include <unistd.h>
#include <signal.h>
#include <pthread.h>
#include <stdlib.h>
#include <time.h>
static pid_t stub_gettid_np(pthread_t t) { (void)t; return 0; }
#define pthread_gettid_np stub_gettid_np
static int late_tgkill(pid_t pid, pid_t tid, int sig);
#define tgkill(p, t, s) late_tgkill((p), (t), (s))
#include "bionic_tgkill_contracts.h"
static int g_late_ms;
/* השולח מאחר פעם אחת, בשלב ה-ping-pong בלבד: האות הראשון שלו נשלח אחרי g_late_ms. */
static int late_tgkill(pid_t pid, pid_t tid, int sig) {
  static int done_once;
  if (g_late_ms > 0 && !done_once && g_tk_token != 0 &&
      __atomic_load_n(&g_tk_pong_done, __ATOMIC_ACQUIRE) < 2) {
    done_once = 1;
    struct timespec ts = { g_late_ms / 1000, (long)(g_late_ms % 1000) * 1000000 };
    nanosleep(&ts, NULL);
  }
  return (int)syscall(SYS_tgkill, pid, tid, sig);
}
int main(int argc, char** argv) {
  g_late_ms = argc > 1 ? atoi(argv[1]) : 0;
  return BionicTgkillContracts() != 0;
}
'''

FAILURES = 0


def check(name, ok, detail=''):
    global FAILURES
    print(('PASS  ' if ok else 'FAIL  ') + name + (('  ' + detail) if detail and not ok else ''))
    if not ok:
        FAILURES += 1


def run(binary, late_ms, timeout):
    started = time.monotonic()
    proc = subprocess.run([str(binary), str(late_ms)], capture_output=True, timeout=timeout,
                          encoding='utf-8', errors='replace')
    return proc.stdout.replace('\r', ''), time.monotonic() - started


def pingpong(out):
    """שלוש הבדיקות של ה-ping-pong ושורת הנתונים, כפי שהודפסו."""
    result = {}
    for key, text in (('completes', 'ping-pong through futex waits completes'),
                      ('host', 'every host call in the interrupted loops'),
                      ('handlers', 'the handlers ran on the signalled thread')):
        line = next((l for l in out.splitlines() if text in l), '')
        result[key] = line.rstrip().endswith(' ok')
    data = re.search(r'ping-pong: done=(\d+) sent=(\d+) handler runs=(\d+) rounds=(\d+)/(\d+)', out)
    result['data'] = tuple(int(x) for x in data.groups()) if data else None
    return result


def main():
    compiler = shutil.which('gcc') or shutil.which('cc') or shutil.which('clang')
    if not compiler:
        print('לא הורץ: אין מהדר C ב-PATH. הבדיקה הזאת דורשת gcc או clang על Linux.')
        return 2
    with tempfile.TemporaryDirectory() as work:
        source = Path(work) / 'harness.c'
        binary = Path(work) / 'harness'
        source.write_text(HARNESS, encoding='utf-8')
        build = subprocess.run([compiler, '-O1', '-pthread', '-I', str(HEADER_DIR), '-o', str(binary),
                                str(source)], capture_output=True, encoding='utf-8', errors='replace')
        check('ההרנס מתקמפל מול הקובץ האמיתי', build.returncode == 0, build.stderr[-400:])
        if build.returncode != 0:
            return 1

        out, _ = run(binary, 0, 120)
        p = pingpong(out)
        check('בלי איחור: שלוש בדיקות ה-ping-pong עוברות', p['completes'] and p['host'] and p['handlers'], out[-600:])

        out, _ = run(binary, 1500, 120)
        p = pingpong(out)
        check('שולח שמאחר 1.5 שניות: שלוש הבדיקות עוברות', p['completes'] and p['host'] and p['handlers'], out[-600:])
        data = p['data']
        check('שולח שמאחר: ה-ping-pong נמשך עד שה-handler רץ לפחות 20 פעמים',
              data is not None and data[0] == 2 and data[1] > 0 and data[2] >= 20 and data[3] == data[4],
              str(data))

        # מעבר למועד הסיום של חוט 0 (8 שניות): לא נשלח אות בזמן, והבדיקה נכשלת בגלוי
        # וממשיכה הלאה, בלי להיתלות.
        out, elapsed = run(binary, 9500, 120)
        p = pingpong(out)
        check('אות שלא נשלח בזמן נכשל בגלוי (בדיקה 1 ו-3 נכשלות) ולא נתלה',
              not p['completes'] and not p['handlers'] and p['data'] is not None and p['data'][2] == 0
              and elapsed < 60, f'{p} {elapsed:.1f}s')
    print(f'{FAILURES} failure(s)')
    return 1 if FAILURES else 0


if __name__ == '__main__':
    sys.exit(main())
