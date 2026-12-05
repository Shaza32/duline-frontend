package at.nestly.notification_gate;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.os.Build;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;

public final class NotificationGatePlugin implements FlutterPlugin {
    private static final String DATABASE = "duline_notification_authorization.db";
    private MethodChannel channel;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        Context context = binding.getApplicationContext();
        channel = new MethodChannel(
            binding.getBinaryMessenger(),
            "duline/notification_gate",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            binding.getBinaryMessenger().makeBackgroundTaskQueue()
        );
        channel.setMethodCallHandler((call, result) -> {
            if (!"show".equals(call.method)) {
                result.notImplemented();
                return;
            }
            try {
                String userId = call.argument("userId");
                String installationId = call.argument("installationId");
                String tag = call.argument("tag");
                Integer id = call.argument("id");
                if (userId == null || installationId == null || tag == null || id == null) {
                    result.success(null);
                    return;
                }
                result.success(show(
                    context, userId, installationId, tag, id,
                    call.argument("title"), call.argument("body"),
                    call.argument("channelId"), call.argument("channelName"),
                    call.argument("channelDescription")
                ));
            } catch (RuntimeException error) {
                result.error("notification_unavailable", "Notification display unavailable", null);
            }
        });
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
    }

    private static Boolean show(
        Context context, String userId, String installationId, String tag, int id,
        String title, String body, String channelId, String channelName, String channelDescription
    ) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !manager.areNotificationsEnabled()) {
            return false;
        }
        int icon = context.getResources().getIdentifier(
            "ic_stat_duline", "drawable", context.getPackageName()
        );
        if (icon == 0) {
            return false;
        }
        Notification.Builder builder;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel channel = new NotificationChannel(
                channelId, channelName, NotificationManager.IMPORTANCE_HIGH
            );
            channel.setDescription(channelDescription);
            channel.enableVibration(true);
            manager.createNotificationChannel(channel);
            builder = new Notification.Builder(context, channelId);
        } else {
            builder = new Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_SOUND | Notification.DEFAULT_VIBRATE);
        }
        Intent launch = context.getPackageManager()
            .getLaunchIntentForPackage(context.getPackageName());
        if (launch != null) {
            builder.setContentIntent(PendingIntent.getActivity(
                context, 0, launch, PendingIntent.FLAG_IMMUTABLE
            ));
        }
        Notification notification = builder
            .setSmallIcon(icon)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .build();

        // SQLite locks this connection against sqflite writers in any engine.
        // No Flutter reply is needed to end the transaction.
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(
                context.getDatabasePath(DATABASE).getPath(), null, SQLiteDatabase.OPEN_READWRITE
        )) {
            db.beginTransaction();
            boolean posted = false;
            try {
                try (Cursor cursor = db.rawQuery(
                        "SELECT 1 FROM notification_authorization "
                            + "WHERE slot = 1 AND active = 1 AND user_id = ? AND installation_id = ?",
                        new String[] {userId, installationId}
                )) {
                    if (!cursor.moveToFirst() || !hasCredentials(context, userId)) {
                        return null;
                    }
                }
                manager.notify(tag, id, notification);
                posted = true;
                db.setTransactionSuccessful();
                return true;
            } finally {
                try {
                    db.endTransaction();
                } catch (RuntimeException error) {
                    if (posted) {
                        manager.cancel(tag, id);
                    }
                    throw error;
                }
            }
        }
    }

    private static boolean hasCredentials(Context context, String userId) {
        SharedPreferences prefs = context.getSharedPreferences(
            "FlutterSharedPreferences", Context.MODE_PRIVATE
        );
        return userId.equals(prefs.getString("flutter.userId", null))
            && hasValue(prefs.getString("flutter.accessToken", null))
            && hasValue(prefs.getString("flutter.refreshToken", null));
    }

    private static boolean hasValue(String value) {
        return value != null && !value.trim().isEmpty();
    }
}
