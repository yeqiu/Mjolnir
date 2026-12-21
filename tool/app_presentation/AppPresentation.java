package com.yeqiu.mjolnir.shell;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import android.os.UserHandle;
import android.util.Base64;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;

/** A one-shot, non-root ADB shell program; does not install or launch the target app. */
public final class AppPresentation {
    private static final int ICON_SIZE = 128;

    public static void main(String[] args) throws Exception {
        if (args.length != 2) throw new IllegalArgumentException("expected package and user ID");
        int userId = Integer.parseInt(args[1]);

        // app_process has no Application. Bootstrap a Context; all resource
        // loading and rendering below use the Android framework's public APIs.
        Looper.prepareMainLooper();
        Class<?> activityThread = Class.forName("android.app.ActivityThread");
        Object thread = activityThread.getMethod("systemMain").invoke(null);
        Context context = (Context) activityThread.getMethod("getSystemContext").invoke(thread);
        if (userId != 0) {
            UserHandle user = (UserHandle) UserHandle.class.getMethod("of", int.class)
                    .invoke(null, userId);
            context = (Context) Context.class.getMethod("createContextAsUser", UserHandle.class, int.class)
                    .invoke(context, user, 0);
        }

        PackageManager pm = context.getPackageManager();
        ApplicationInfo app = pm.getApplicationInfo(args[0], 0);
        JSONObject result = new JSONObject();
        // loadLabel falls back to the package name if the app has no label.
        String label = pm.getApplicationLabel(app).toString();
        if (!label.equals(app.packageName)) result.put("name", label);
        try {
            Drawable icon = pm.getApplicationIcon(app);
            Bitmap bitmap = Bitmap.createBitmap(ICON_SIZE, ICON_SIZE, Bitmap.Config.ARGB_8888);
            icon.setBounds(0, 0, ICON_SIZE, ICON_SIZE);
            icon.draw(new Canvas(bitmap));
            ByteArrayOutputStream png = new ByteArrayOutputStream();
            if (bitmap.compress(Bitmap.CompressFormat.PNG, 100, png)) {
                result.put("icon", Base64.encodeToString(png.toByteArray(), Base64.NO_WRAP));
            }
        } catch (RuntimeException ignored) {
            // A broken icon should not prevent returning the localized label.
        }
        FileOutputStream stdout = new FileOutputStream(FileDescriptor.out);
        stdout.write(("MJOLNIR_APP " + Base64.encodeToString(
                result.toString().getBytes(StandardCharsets.UTF_8), Base64.NO_WRAP) + "\n")
                .getBytes(StandardCharsets.UTF_8));
        stdout.flush();
        System.exit(0);
    }
}
