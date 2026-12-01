/*
 * Copyright (C) 2026 The Gesher HaMeitarim Authors (גשר המיתרים); SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
 */
package com.gesher.server;

import android.app.IWallpaperManager;
import android.app.wallpaper.WallpaperDescription;
import android.content.ComponentName;

/**
 * {@code wallpaper}: מכשיר בלי טפט של אנדרואיד, כמו טלוויזיה או שעון שאין בהם. מחשב Windows
 * לא מפעיל כאן רקע של אנדרואיד, ולכן השירות לא מעמיד פנים שיש כזה:
 * <ul>
 * <li>{@code isWallpaperSupported} ו-{@code isSetWallpaperAllowed} עונים false, וכך אפליקציה
 * שבודקת לפני ששולחת רקע לא שולחת;
 * <li>שאילתות (צבעים, מידע, מזהה) עונות "אין טפט": null, או -1 למזהה;
 * <li>רישום מאזין לשינוי צבעים מתקבל ולא יופעל לעולם, כמו התראת שעון מעורר שלא מגיעה;
 * <li>פעולה ששומרת או משנה טפט ({@code setWallpaperComponent}, {@code clearWallpaper},
 * {@code setWallpaperDimAmount}) נכשלת ב-{@link SecurityException}, ולא מדווחת הצלחה על
 * משהו שלא קרה. {@code setWallpaper} עונה בלי מתאר קובץ (null), ו-{@code WallpaperManager}
 * מדווח לאפליקציה שהקובץ לא נקבע.
 * </ul>
 * בלי השירות הזה {@code WallpaperManager} נוצר בלי {@code Globals}, וכל אפליקציה שקוראת
 * {@code addOnColorsChangedListener} (למשל Halachic Prayer Times) קורסת ב-NullPointerException
 * כבר בהקמת ה-Application.
 */
final class WallpaperService extends IWallpaperManager.Default {
    @Override
    public boolean isWallpaperSupported(String callingPackage) {
        return false;
    }

    @Override
    public boolean isSetWallpaperAllowed(String callingPackage) {
        return false;
    }

    @Override
    public int getWallpaperIdForUser(int which, int userId) {
        return -1;  // אין טפט
    }

    @Override
    public void setWallpaperComponent(ComponentName name) {
        throw new SecurityException(NO_WALLPAPER);
    }

    @Override
    public void setWallpaperComponentChecked(WallpaperDescription description,
            String callingPackage, int which, int userId) {
        throw new SecurityException(NO_WALLPAPER);
    }

    @Override
    public void clearWallpaper(String callingPackage, int which, int userId) {
        throw new SecurityException(NO_WALLPAPER);
    }

    @Override
    public void setWallpaperDimAmount(float dimAmount) {
        throw new SecurityException(NO_WALLPAPER);
    }

    private static final String NO_WALLPAPER = "This device has no Android wallpaper to change";
}
