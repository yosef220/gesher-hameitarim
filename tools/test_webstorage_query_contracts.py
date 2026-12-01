#!/usr/bin/env python3
# Copyright (C) 2026 The Gesher Authors; SPDX-License-Identifier: Apache-2.0
"""Execute the production per-origin WebStorage usage/quota query (WebStorageQueries.java).

Derived from the storage half of PR #391's tools/test_service_worker_contracts.py
(palmoni5); the worker half is not part of this repository's product.
Android framework scheduling and the native bridge are recording seams: the
Looper hand-off, the native admission result and the Chromium JSON are supplied
by the fixture. No browser, profile or network is used. The real quota-manager
values are verified on Windows by tests/windows/webview/Storage.ps1.
"""
from pathlib import Path
import argparse
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
STUBS = {
'android/os/Looper.java': '''package android.os; public class Looper { public static final Looper MAIN=new Looper(); public static Looper myLooper(){return MAIN;} public static Looper getMainLooper(){return MAIN;} }''',
'android/os/Handler.java': '''package android.os; public class Handler { public static int posts; public Handler(Looper l){} public boolean post(Runnable r){posts++;r.run();return true;} }''',
'android/content/Context.java': '''package android.content; public class Context { }''',
'android/app/ActivityThread.java': '''package android.app; public class ActivityThread { public static int calls; public static android.content.Context app; public static android.content.Context currentApplication(){calls++;return app;} }''',
'android/webkit/ValueCallback.java': '''package android.webkit; public interface ValueCallback<T>{void onReceiveValue(T value);}''',
'com/gesher/app/webview/GesherWebView.java': '''package com.gesher.app.webview; final class GesherWebView { static boolean fail; static int configurations; static void configure(android.content.Context c){configurations++;if(fail)throw new IllegalStateException("configuration unavailable");} }''',
'com/gesher/app/webview/WebView2Host.java': '''package com.gesher.app.webview;
final class WebView2Host {
 interface GlobalCallback {void onResult(int t,int hr,String v);}
 static boolean accepted=true; static int queries; static String origin; static GlobalCallback pending;
 static boolean queryOriginStorage(String o,GlobalCallback cb){queries++;origin=o;if(!accepted)return false;pending=cb;return true;}
}''',
'org/json/JSONObject.java': '''package org.json;
// Recording scalar-parser boundary; this fixture does not validate org.json itself.
public class JSONObject { private final String s; public JSONObject(String s){this.s=s;}
 public Object get(String key) throws Exception {java.util.regex.Matcher m=java.util.regex.Pattern.compile("\\\""+key+"\\\"\\\\s*:\\\\s*([^,}]+)").matcher(s);if(!m.find())throw new Exception();String v=m.group(1).trim();if(v.startsWith("\\""))return v;if(v.equals("null"))return null;if(!v.contains(".")&&!v.contains("e")&&!v.contains("E"))return Long.valueOf(v);return Double.valueOf(v);}
}''',
}

TEST = r'''package com.gesher.app.webview;
public class WebStorageQueryHost {
 static int checks;
 static void check(boolean v,String m){checks++;if(!v)throw new AssertionError(m);}
 public static void main(String[] args) throws Exception {
  android.app.ActivityThread.app=new android.content.Context();
  final long[] value={-1};final int[] calls={0};
  WebStorageQueries.query("https://storage.invalid",false,v->{value[0]=v;calls[0]++;});
  check(value[0]==-1&&WebView2Host.origin.equals("https://storage.invalid"),"asynchronous native query forwarding");
  WebView2Host.pending.onResult(3,0,"{\"usage\":1234,\"quota\":99999}");
  check(value[0]==1234&&calls[0]==1,"actual usage delivered");WebView2Host.pending.onResult(3,0,"{\"usage\":9}");check(calls[0]==1,"duplicate native callback ignored");
  WebStorageQueries.query("https://storage.invalid",true,v->value[0]=v);WebView2Host.pending.onResult(3,0,"{\"usage\":1234,\"quota\":99999}");check(value[0]==99999,"actual quota not invented");
  WebStorageQueries.query("https://storage.invalid",false,v->value[0]=v);WebView2Host.pending.onResult(3,-1,"{\"usage\":1234}");check(value[0]==0,"backend error returns Android zero failure value");
  WebStorageQueries.query("https://storage.invalid",false,v->value[0]=v);WebView2Host.pending.onResult(2,0,"{\"usage\":1234}");check(value[0]==0,"a result of another kind is not a measurement");
  WebView2Host.accepted=false;WebStorageQueries.query("bad",false,v->value[0]=v);check(value[0]==0,"rejected admission completes callback");
  int before=WebView2Host.queries;WebStorageQueries.query("https://x.invalid",false,null);check(WebView2Host.queries==before,"null callback creates no native work");
  for(String json:new String[]{"{}","{\"usage\":-1}","{\"usage\":-1.0}","{\"usage\":1.5}","{\"usage\":\"1234\"}","{\"usage\":1e30}","{\"usage\":null}"})check(WebStorageQueries.measurement(json,false)==0,"invalid measurement rejected: "+json);
  check(WebStorageQueries.measurement("{\"usage\":9223372036854775807}",false)==Long.MAX_VALUE,"integer quota values retain long precision");
  GesherWebView.fail=true;value[0]=-1;WebStorageQueries.query("https://storage.invalid",false,v->value[0]=v);GesherWebView.fail=false;
  check(value[0]==0,"configuration failure still completes once");
  check(android.os.Handler.posts>=4,"callback handed to calling Looper");
  System.out.println("WebStorage per-origin usage/quota query contracts: "+checks+" checks passed");
 }
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--java-home', required=True, type=Path)
    parser.add_argument('--core-classes', type=Path, help='Optional actual Android org.json classes')
    args = parser.parse_args()
    files = dict(STUBS)
    if args.core_classes:
        del files['org/json/JSONObject.java']
    files['com/gesher/app/webview/WebStorageQueries.java'] = (
        ROOT / 'app/java/com/gesher/app/webview/WebStorageQueries.java').read_text(encoding='utf-8')
    files['com/gesher/app/webview/WebStorageQueryHost.java'] = TEST
    with tempfile.TemporaryDirectory(prefix='gesher-webstorage-query-') as tmp:
        work = Path(tmp)
        for name, text in files.items():
            path = work / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding='utf-8')
        classpath = str(work) + (os.pathsep + str(args.core_classes.resolve()) if args.core_classes else '')
        subprocess.run([str(args.java_home / 'bin/javac'), '-encoding', 'UTF-8', '-cp', classpath, '-d', str(work),
                        *(str(work / name) for name in files)], check=True, timeout=60)
        result = subprocess.run([str(args.java_home / 'bin/java'), '-XX:-UsePerfData', '-Xmx128m', '-cp', classpath,
                                 'com.gesher.app.webview.WebStorageQueryHost'],
                                capture_output=True, text=True, timeout=20)
        print(result.stdout, end='')
        print(result.stderr, end='')
        result.check_returncode()


if __name__ == '__main__':
    main()
