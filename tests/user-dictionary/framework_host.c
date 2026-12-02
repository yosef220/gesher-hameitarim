/* Copyright (C) 2026 The Gesher Authors; SPDX-License-Identifier: Apache-2.0 */
/* Declared JNI identity/initialization boundary. No SQLite or Binder transport
 * emulation: this host fixture checks actual Java denial/metadata only. */
#define Java_libcore_io_Linux_nativeGetuid dictionary_original_getuid
#include "../scheduler/framework_host.c"
#undef Java_libcore_io_Linux_nativeGetuid
JNIEXPORT jint JNICALL Java_libcore_io_Linux_nativeGetuid(JNIEnv* env, jclass cls) {
    return 10000; /* Deliberately reproduce the legacy shared guest UID. */
}

/* גבול ה-JNI של Binder בלבד: StrictMode שומר את מדיניות החוט הנוכחי גם ב-Binder (setThreadStrictModePolicy),
 * ו-SharedLibraryRegistry.resolveSystem עוטף את קריאת ההגדרות של המערכת ב-allowThreadDiskReads ובשחזור המדיניות.
 * בלי המימוש הזה, בנייה של ApkPackage עם ספרייה נדרשת (מסלול ה-resolver האמיתי, שהבדיקה בודקת בכוונה) נופלת ב-
 * UnsatisfiedLinkError במקום להחזיר INSTALL_FAILED_MISSING_SHARED_LIBRARY. בארח הערך הוא פר חוט, כמו ש-
 * IPCThreadState של libbinder שומר אותו (אותו גבול כמו ב-tests/location/framework_host.c). אין כאן העברת Binder. */
static _Thread_local jint strict_mode_policy;
JNIEXPORT void JNICALL Java_android_os_Binder_setThreadStrictModePolicy(JNIEnv* env, jclass type, jint policy) {
    strict_mode_policy = policy;
}
JNIEXPORT jint JNICALL Java_android_os_Binder_getThreadStrictModePolicy(JNIEnv* env, jclass type) {
    return strict_mode_policy;
}
