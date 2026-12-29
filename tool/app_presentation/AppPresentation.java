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
        if (args.length != 2 && !(args.length == 3 && "--list".equals(args[0]))) {
            throw new IllegalArgumentException("expected package and user ID or --list user category");
        }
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
        FileOutputStream stdout = new FileOutputStream(FileDescriptor.out);
        if ("--list".equals(args[0])) {
            boolean system = "system".equals(args[2]);
            for (ApplicationInfo app : pm.getInstalledApplications(0)) {
                if (((app.flags & (ApplicationInfo.FLAG_SYSTEM
                        | ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) != 0) != system) continue;
                JSONObject result = describe(pm, app, 56);
                result.put("package", app.packageName);
                write(stdout, "MJOLNIR_LIST ", result);
            }
            stdout.write("MJOLNIR_LIST_END\n".getBytes(StandardCharsets.UTF_8));
        } else {
            ApplicationInfo app = pm.getApplicationInfo(args[0], 0);
            write(stdout, "MJOLNIR_APP ", describe(pm, app, ICON_SIZE));
        }
        stdout.flush();
        System.exit(0);
    }

    private static JSONObject describe(PackageManager pm, ApplicationInfo app, int size)
            throws Exception {
        JSONObject result = new JSONObject();
        try {
            String label = pm.getApplicationLabel(app).toString();
            if (!label.equals(app.packageName)) result.put("name", label);
        } catch (RuntimeException ignored) {
            // Omit a broken label without losing the whole application list.
        }
        Bitmap bitmap = null;
        try {
            Drawable icon = pm.getApplicationIcon(app);
            bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
            icon.setBounds(0, 0, size, size);
            icon.draw(new Canvas(bitmap));
            ByteArrayOutputStream png = new ByteArrayOutputStream();
            if (bitmap.compress(Bitmap.CompressFormat.PNG, 100, png)) {
                result.put("icon", Base64.encodeToString(png.toByteArray(), Base64.NO_WRAP));
            }
        } catch (RuntimeException ignored) {
            // A broken icon should not prevent returning the localized label.
        } finally {
            if (bitmap != null) bitmap.recycle();
        }
        return result;
    }

    private static void write(FileOutputStream out, String prefix, JSONObject value)
            throws Exception {
        out.write((prefix + Base64.encodeToString(
                value.toString().getBytes(StandardCharsets.UTF_8), Base64.NO_WRAP) + "\n")
                .getBytes(StandardCharsets.UTF_8));
    }
}
