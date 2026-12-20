package beat;

import android.app.Notification;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;

/**
 * Keeps beat running while it plays. Android freezes an app that has left the screen after a
 * minute or so, and a frozen app cannot feed the audio device; an app with a foreground service of
 * the media-playback type is left alone. The service holds the playback notification MediaBridge
 * builds, and does nothing else: the player itself is in the app's native code.
 *
 * It is started when playback is wanted and taken out of the foreground when playback pauses,
 * keeping the notification, so a paused app can be frozen and swiped away as usual. A start that
 * the platform refuses keeps the notification so MediaBridge can retry it while playback is wanted.
 */
public final class PlaybackService extends Service {
	private static final int NOTIFICATION = 1;

	private static Notification notification;
	private static PlaybackService running;
	/** Whether a foreground-service start was accepted and has not reached onStartCommand yet. */
	private static boolean starting;
	/** Whether release() or stop() ran while that start was still on its way. */
	private static boolean cancelStart;
	private boolean foreground;

	/** Whether the service is running and has become the foreground service. */
	static boolean isRunning() {
		return running != null && running.foreground;
	}

	/**
	 * Shows `shown` as the foreground notification, starting the service if it is not running.
	 * Returns whether the start request was accepted; a refusal leaves the notification stored so
	 * the caller can retry later instead of losing it.
	 */
	static boolean hold(Context context, Notification shown) {
		notification = shown;
		if (running != null) {
			running.promote();
			return true;
		}
		try {
			Intent intent = new Intent(context, PlaybackService.class);
			if (Build.VERSION.SDK_INT >= 26) {
				context.startForegroundService(intent);
			} else {
				context.startService(intent);
			}
			starting = true;
			cancelStart = false;
			return true;
		} catch (RuntimeException refused) {
			// Android refuses a foreground service started from the background. The notification
			// is still posted by MediaBridge, and the caller retries while playback is wanted.
			return false;
		}
	}

	/** Leaves the foreground, keeping the notification on screen, and stops the service. */
	static void release() {
		PlaybackService service = running;
		if (service == null) {
			if (starting) {
				// The service is on its way; let it promote and then stop itself with the
				// notification it was given, rather than starting without one.
				cancelStart = true;
			} else {
				// Nothing should keep the last notification, and the album art it holds, in memory.
				notification = null;
			}
			return;
		}
		// Nothing should keep the last notification, and the album art it holds, in memory.
		notification = null;
		service.foreground = false;
		if (Build.VERSION.SDK_INT >= 24) {
			service.stopForeground(Service.STOP_FOREGROUND_DETACH);
		} else {
			service.stopForeground(false);
		}
		service.stopSelf();
	}

	/**
	 * Takes the service out of the foreground and stops it, notification and all: the app is
	 * leaving, so nothing is left for the system to restart. `START_NOT_STICKY` keeps a deliberate
	 * stop from being a crash to come back from.
	 */
	static void stop() {
		PlaybackService service = running;
		if (service == null) {
			if (starting) {
				cancelStart = true;
			} else {
				notification = null;
			}
			return;
		}
		notification = null;
		service.foreground = false;
		if (Build.VERSION.SDK_INT >= 24) {
			service.stopForeground(Service.STOP_FOREGROUND_REMOVE);
		} else {
			service.stopForeground(true);
		}
		service.stopSelf();
	}

	@Override
	public void onCreate() {
		super.onCreate();
		running = this;
	}

	@Override
	public int onStartCommand(Intent intent, int flags, int startId) {
		starting = false;
		if (cancelStart) {
			cancelStart = false;
			// A service started with startForegroundService must enter the foreground before
			// stopping; then it leaves it without keeping the notification or the service.
			promote();
			foreground = false;
			if (Build.VERSION.SDK_INT >= 24) {
				stopForeground(Service.STOP_FOREGROUND_DETACH);
			} else {
				stopForeground(false);
			}
			notification = null;
			stopSelf();
			return START_NOT_STICKY;
		}
		promote();
		return START_NOT_STICKY;
	}

	private void promote() {
		if (notification == null || foreground) return;
		foreground = true;
		if (Build.VERSION.SDK_INT >= 29) {
			startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
		} else {
			startForeground(NOTIFICATION, notification);
		}
	}

	@Override
	public void onDestroy() {
		if (running == this) running = null;
		foreground = false;
		starting = false;
		notification = null;
		super.onDestroy();
	}

	@Override
	public IBinder onBind(Intent intent) {
		return null;
	}
}
