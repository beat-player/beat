package beat;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.drawable.Icon;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import java.util.function.IntSupplier;

/**
 * The media session, lock-screen controls and playback notification of a NativeActivity app.
 *
 * Lua cannot subclass MediaSession.Callback, so this class is in the APK's classes.dex and driven
 * only through framework interfaces Lua can call by name:
 *   accept(Context)  once, to set up on the main thread;
 *   accept(Bundle)   whenever what is playing changes (see the keys in `update`);
 *   getAsInt()       to take the next command a control sent, -1 when there is none. A seek is
 *                    one value too, -2 - the position in milliseconds, so it is never read half.
 *                    Audio focus changes and a media stream falling silent arrive the same way;
 *   run()            to drop the notification, the foreground service and the session for good,
 *                    before the process leaves, and wait until it is done.
 * Every Android call happens on the main thread; the queue is the only state the Lua thread reads.
 */
public final class MediaBridge extends MediaSession.Callback
	implements Consumer<Object>, IntSupplier, Runnable {
	public static final int PLAY = 1;
	public static final int PAUSE = 2;
	public static final int NEXT = 3;
	public static final int PREVIOUS = 4;
	public static final int STOP = 5;
	/** Playback paused because another app took focus for a while; the gain that follows resumes it. */
	public static final int FOCUS_PAUSE = 6;
	/** The other app is done: play again what the transient loss paused. */
	public static final int FOCUS_RESUME = 7;
	/** Another app took focus for good: pause and stay paused. */
	public static final int FOCUS_LOSS = 8;
	/** The media volume reached zero while playing: pause and stay paused. */
	public static final int VOLUME_ZERO = 9;
	/** The player's X: stop, drop the notification and the session, and leave the app. */
	public static final int CLOSE = 10;

	private static final String CHANNEL = "playback";
	private static final int NOTIFICATION = 1;
	private static final String ACTION = "beat.MEDIA_CONTROL";
	/** How soon to look again while the foreground service is being started. */
	private static final long RETRY_START_MS = 100;
	/** How long to wait before retrying a refused service start or focus request. */
	private static final long RETRY_MS = 1000;
	/** The PlaybackState custom action whose button is the player's X, on Android 13 and later. */
	private static final String ACTION_CLOSE = "beat.MEDIA_CLOSE";
	private static final long ACTIONS = PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE
		| PlaybackState.ACTION_PLAY_PAUSE | PlaybackState.ACTION_SKIP_TO_NEXT
		| PlaybackState.ACTION_SKIP_TO_PREVIOUS | PlaybackState.ACTION_SEEK_TO | PlaybackState.ACTION_STOP;

	private final ConcurrentLinkedQueue<Integer> commands = new ConcurrentLinkedQueue<>();
	private final Handler main = new Handler(Looper.getMainLooper());

	private Context context;
	private MediaSession session;
	private NotificationManager notifications;
	private PendingIntent open;
	private String artPath;
	private Bitmap art;
	private Icon mark;

	private AudioManager audio;
	private AudioFocusRequest focusRequest;
	/** Whether the session currently holds audio focus, or believes it does. */
	private boolean focusHeld;
	/** Whether a delayed focus request is waiting for AUDIOFOCUS_GAIN. */
	private boolean focusDelayed;
	/** Whether playback is paused for a transient focus loss, so the gain may resume it. */
	private boolean pausedByFocus;
	/** Whether a transient loss is outstanding, so its gain still has a pause to undo. */
	private boolean transientPause;
	/** Whether losing focus and a silent media stream should pause, from "Pause for other audio". */
	private boolean pauseForOtherAudio = true;
	/** Whether the user wants playback, as of the last report; focus and the FGS follow this. */
	private boolean wantsPlay;
	/** Whether sound is heard, as of the last report; the notification shows this. */
	private boolean audible;
	/** Whether the session has been made active, so a repeat report need not tell it again. */
	private boolean active;
	/** What the last report showed, so one that only moved the playhead need not rebuild it. */
	private String reportedTitle;
	private String reportedArtist;
	private String reportedAlbum;
	private long reportedDuration;
	private boolean watchingVolume;
	private int lastVolume;
	private Notification shownNotification;
	private boolean retryScheduled;

	private final Runnable retryTask = this::retry;

	private final AudioManager.OnAudioFocusChangeListener focusListener = this::onFocusChange;

	/** Hears the media stream's volume change while playing, and not at all otherwise. */
	private final BroadcastReceiver volumeReceiver = new BroadcastReceiver() {
		@Override
		public void onReceive(Context ignored, Intent intent) {
			if (intent.getIntExtra("android.media.EXTRA_VOLUME_STREAM_TYPE", -1) != AudioManager.STREAM_MUSIC) return;
			int volume = audio == null ? -1 : audio.getStreamVolume(AudioManager.STREAM_MUSIC);
			if (pauseForOtherAudio && audible && volume == 0 && lastVolume > 0) {
				commands.add(VOLUME_ZERO);
			}
			if (volume >= 0) lastVolume = volume;
		}
	};

	@Override
	public int getAsInt() {
		Integer next = commands.poll();
		return next == null ? -1 : next;
	}

	@Override
	public void accept(Object value) {
		if (value instanceof Context) {
			Context given = (Context) value;
			main.post(() -> start(given));
		} else if (value instanceof Bundle) {
			Bundle state = (Bundle) value;
			main.post(() -> update(state));
		}
	}

	private void start(Context given) {
		if (session != null) return;
		context = given.getApplicationContext();
		notifications = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
		audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
		if (Build.VERSION.SDK_INT >= 26 && audio != null) {
			focusRequest = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
				.setAudioAttributes(new AudioAttributes.Builder()
					.setUsage(AudioAttributes.USAGE_MEDIA)
					.setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
					.build())
				.setOnAudioFocusChangeListener(focusListener, main)
				// Ducking is the system's job: it lowers this stream itself on API 26 and later.
				.setWillPauseWhenDucked(false)
				.setAcceptsDelayedFocusGain(true)
				.build();
		}
		if (Build.VERSION.SDK_INT >= 26) {
			NotificationChannel channel = new NotificationChannel(CHANNEL, "Playback", NotificationManager.IMPORTANCE_LOW);
			channel.setShowBadge(false);
			notifications.createNotificationChannel(channel);
		}

		Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
		if (launch != null) {
			launch.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
			open = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE);
		}

		// The notification's buttons are broadcasts to this process; older systems draw them, newer
		// ones draw the session's own controls, which come back through the callback below.
		BroadcastReceiver receiver = new BroadcastReceiver() {
			@Override
			public void onReceive(Context ignored, Intent intent) {
				commands.add(intent.getIntExtra("command", -1));
			}
		};
		IntentFilter filter = new IntentFilter(ACTION);
		if (Build.VERSION.SDK_INT >= 33) {
			context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
		} else {
			context.registerReceiver(receiver, filter);
		}

		session = new MediaSession(context, "beat");
		session.setCallback(this, main);
		if (open != null) session.setSessionActivity(open);
		mark = drawMark();
	}

	/**
	 * The note head under the mark's B: where it starts in the icon's 512-unit space, then each curve
	 * relative to where the one before it ended (control, control, end), as beat-icon.svg draws it.
	 */
	private static final float[] NOTE_HEAD = {
		-1.3f, 0.4f, -2.6f, 0.7f, -3.9f, 1f,
		-1.2f, 0.4f, -2.5f, 0.9f, -3.8f, 1.3f,
		-1.2f, 0.5f, -2.4f, 1f, -3.7f, 1.6f,
		-1.2f, 0.5f, -2.4f, 1.1f, -3.6f, 1.7f,
		-1.1f, 0.6f, -2.3f, 1.3f, -3.4f, 2f,
		-1.2f, 0.7f, -2.3f, 1.4f, -3.4f, 2.2f,
		-1.1f, 0.8f, -2.1f, 1.6f, -3.2f, 2.4f,
		-1f, 0.9f, -2f, 1.8f, -3f, 2.7f,
		-0.9f, 0.9f, -1.8f, 1.9f, -2.7f, 2.9f,
		-0.9f, 1f, -1.7f, 2f, -2.5f, 3.1f,
		-0.8f, 1.1f, -1.5f, 2.2f, -2.2f, 3.4f,
		-0.7f, 1.1f, -1.3f, 2.3f, -1.8f, 3.5f,
		-0.5f, 1.3f, -1f, 2.5f, -1.3f, 3.8f,
		-0.3f, 1.3f, -0.6f, 2.6f, -0.8f, 3.9f,
		-0.1f, 1.4f, -0.1f, 2.7f, -0.1f, 4f,
		0.1f, 1.4f, 0.3f, 2.7f, 0.7f, 4f,
		0.3f, 1.3f, 0.8f, 2.5f, 1.4f, 3.7f,
		0.5f, 1.2f, 1.2f, 2.4f, 2f, 3.5f,
		0.8f, 1f, 1.7f, 2f, 2.7f, 3f,
		0.9f, 0.9f, 2f, 1.7f, 3.1f, 2.5f,
		1.1f, 0.7f, 2.3f, 1.4f, 3.4f, 2f,
		1.2f, 0.6f, 2.5f, 1.1f, 3.7f, 1.6f,
		1.3f, 0.4f, 2.6f, 0.8f, 3.9f, 1.1f,
		1.2f, 0.4f, 2.6f, 0.6f, 3.9f, 0.8f,
		1.3f, 0.2f, 2.6f, 0.4f, 4f, 0.4f,
		1.3f, 0.1f, 2.6f, 0.2f, 4f, 0.2f,
		1.3f, -0.1f, 2.6f, -0.1f, 4f, -0.2f,
		1.3f, -0.1f, 2.6f, -0.3f, 3.9f, -0.5f,
		1.4f, -0.2f, 2.7f, -0.4f, 4f, -0.7f,
		1.3f, -0.3f, 2.6f, -0.6f, 3.9f, -1f,
		1.2f, -0.4f, 2.5f, -0.8f, 3.8f, -1.2f,
		1.2f, -0.5f, 2.5f, -1f, 3.7f, -1.5f,
		1.2f, -0.5f, 2.4f, -1.1f, 3.6f, -1.7f,
		1.2f, -0.6f, 2.4f, -1.2f, 3.5f, -1.9f,
		1.2f, -0.7f, 2.3f, -1.4f, 3.4f, -2.1f,
		1.1f, -0.8f, 2.2f, -1.6f, 3.3f, -2.4f,
		1f, -0.8f, 2f, -1.7f, 3f, -2.6f,
		1f, -0.9f, 1.9f, -1.8f, 2.8f, -2.8f,
		0.9f, -1f, 1.8f, -2f, 2.6f, -3.1f,
		0.8f, -1f, 1.6f, -2.1f, 2.3f, -3.3f,
		0.7f, -1.1f, 1.3f, -2.3f, 1.9f, -3.5f,
		0.6f, -1.2f, 1.1f, -2.4f, 1.5f, -3.7f,
		0.4f, -1.3f, 0.7f, -2.6f, 0.9f, -3.9f,
		0.2f, -1.3f, 0.2f, -2.7f, 0.3f, -4f,
		0f, -1.3f, 0f, -2.7f, 0f, -4f,
		0f, -1.3f, 0f, -2.7f, 0f, -4f,
		0f, -1.3f, 0f, -2.7f, 0f, -4f,
		0f, -1.3f, 0f, -2.7f, 0f, -4f,
		0f, -1.3f, 0f, -2.7f, 0f, -4f,
		0f, -1.3f, 0f, -2.7f, 0f, -4f,
		0f, -1.4f, 0f, -2.7f, 0f, -4f,
		0f, -1.4f, 0f, -2.7f, 0f, -4f,
		0f, -1.4f, 0f, -2.7f, 0f, -4f,
		0f, -1.4f, 0f, -2.7f, 0f, -4f,
		0f, -1.4f, 0f, -2.7f, 0f, -4f,
		0f, -1.4f, 0.4f, -3.1f, 0f, -4f,
		-0.4f, -1f, -1.1f, -1.6f, -2.2f, -1.9f,
		-1f, -0.3f, -2.6f, 0f, -4f, 0f,
		-1.3f, 0f, -2.6f, 0f, -4f, 0f,
		-1.3f, 0f, -2.6f, 0f, -4f, 0f,
		-1.3f, 0f, -2.6f, 0f, -4f, 0f,
		-1.3f, 0f, -2.6f, 0f, -4f, 0f,
		-1.3f, 0f, -2.6f, 0f, -4f, 0f,
		-1.3f, 0f, -3f, -0.4f, -4f, 0f,
		-1f, 0.4f, -1.5f, 1.2f, -1.8f, 2.2f,
		-0.3f, 1f, 0f, 2.7f, 0f, 4f,
		0f, 1.3f, 0.1f, 2.7f, 0f, 4f,
		-0.1f, 1.3f, -0.2f, 2.7f, -0.4f, 4f,
		-0.3f, 1.3f, -0.8f, 2.5f, -1.4f, 3.7f,
		-0.5f, 1.2f, -1.3f, 2.4f, -2.1f, 3.4f,
		-0.8f, 1.1f, -1.7f, 2f, -2.8f, 2.9f,
		-1f, 0.8f, -2.2f, 1.5f, -3.3f, 2.1f,
		-1.2f, 0.6f, -2.5f, 1f, -3.8f, 1.4f
	};

	/**
	 * The status bar's icon: beat's mark, the B on its staff, white on nothing. Android draws a small
	 * icon from its alpha alone, so the launcher icon -- a filled tile -- shows as a blank square.
	 * This is beat-icon.svg without its tile: the staff clipped to the tile's rounded square, the B
	 * stroked and the note head filled, with the tile's square filling the bitmap.
	 */
	private static Icon drawMark() {
		int side = 96;
		Bitmap bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888);
		Canvas canvas = new Canvas(bitmap);
		// The tile spans 16 to 496 of the icon's 512 units on both axes.
		canvas.scale(side / 480f, side / 480f);
		canvas.translate(-16f, -16f);

		Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
		stroke.setColor(0xffffffff);
		stroke.setStyle(Paint.Style.STROKE);
		stroke.setStrokeCap(Paint.Cap.ROUND);
		stroke.setStrokeJoin(Paint.Join.ROUND);

		// The staff: three lines tilted with the mark, cut off at the tile's edge.
		canvas.save();
		Path tile = new Path();
		tile.addRoundRect(16f, 16f, 496f, 496f, 112f, 112f, Path.Direction.CW);
		canvas.clipPath(tile);
		canvas.translate(0f, 24.120934f);
		canvas.rotate(-10f, 256f, 256f);
		stroke.setStrokeWidth(10.4356f);
		canvas.drawLine(-59.747669f, 92.823326f, 629.40387f, 103.34303f, stroke);
		stroke.setStrokeWidth(10f);
		canvas.drawLine(-60f, 201f, 572f, 201f, stroke);
		canvas.drawLine(-60f, 309f, 572f, 309f, stroke);
		canvas.restore();

		// The B and its stem, and the note head at the stem's foot.
		canvas.save();
		canvas.rotate(-10f, 400.41614f, 268.63477f);
		canvas.translate(3f, -3f);
		Path letter = new Path();
		letter.moveTo(206f, 96f);
		letter.rLineTo(66f, 0f);
		letter.rCubicTo(50f, 0f, 72f, 24f, 72f, 52f);
		letter.rCubicTo(0f, 28f, -22f, 56f, -72f, 56f);
		letter.rLineTo(-66f, 0f);
		letter.rLineTo(82f, 0f);
		letter.rCubicTo(56f, 0f, 84f, 26f, 84f, 56f);
		letter.rCubicTo(0f, 32f, -28f, 52f, -84f, 52f);
		letter.rLineTo(-82f, 0f);
		letter.rMoveTo(0f, -216f);
		letter.rLineTo(0f, 234f);
		stroke.setStrokeWidth(32f);
		canvas.drawPath(letter, stroke);

		Path head = new Path();
		head.moveTo(176.2f, 345.7f);
		for (int at = 0; at < NOTE_HEAD.length; at += 6) {
			head.rCubicTo(NOTE_HEAD[at], NOTE_HEAD[at + 1], NOTE_HEAD[at + 2], NOTE_HEAD[at + 3], NOTE_HEAD[at + 4],
				NOTE_HEAD[at + 5]);
		}
		head.close();
		Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
		fill.setColor(0xffffffff);
		canvas.drawPath(head, fill);
		canvas.restore();
		return Icon.createWithBitmap(bitmap);
	}

	/**
	 * Keys: "active" (boolean; false drops the notification and the session's controls), "title",
	 * "artist", "album", "art" (a picture file), "duration" and "position" (milliseconds),
	 * "wantsPlay" (boolean; the user wants playback), "audible" (boolean; sound is heard right
	 * now), "pausedByFocus" (boolean) and "pauseForOtherAudio" (boolean).
	 */
	private void update(Bundle state) {
		if (session == null) return;

		boolean pauseBefore = pauseForOtherAudio;
		pauseForOtherAudio = state.getBoolean("pauseForOtherAudio", true);
		if (!pauseForOtherAudio) pausedByFocus = false;
		if (!state.getBoolean("active")) {
			wantsPlay = false;
			audible = false;
			active = false;
			pausedByFocus = false;
			transientPause = false;
			shownNotification = null;
			cancelRetry();
			stopVolumeWatch();
			abandonFocus();
			PlaybackService.release();
			notifications.cancel(NOTIFICATION);
			session.setActive(false);
			// The notification and the cover are what keep the album art in memory; both are gone
			// now, and the next report starts afresh.
			artPath = null;
			art = null;
			reportedTitle = null;
			reportedArtist = null;
			reportedAlbum = null;
			reportedDuration = 0;
			return;
		}

		String title = state.getString("title", "");
		String artist = state.getString("artist", "");
		String album = state.getString("album", "");
		String cover = state.getString("art");
		if (cover != null && cover.isEmpty()) cover = null;
		long duration = state.getLong("duration");
		long position = state.getLong("position");
		boolean wants = state.getBoolean("wantsPlay", state.getBoolean("playing"));
		boolean heard = state.getBoolean("audible", state.getBoolean("playing"));
		boolean wasWants = wantsPlay;
		boolean wasAudible = audible;
		if (state.containsKey("pausedByFocus")) pausedByFocus = state.getBoolean("pausedByFocus");
		if (wants && !wasWants) pausedByFocus = false;

		boolean sameTrack = active
			&& title.equals(reportedTitle)
			&& artist.equals(reportedArtist)
			&& album.equals(reportedAlbum)
			&& duration == reportedDuration
			&& (cover == null ? artPath == null : cover.equals(artPath));
		if (sameTrack && wants == wasWants && heard == wasAudible && pauseBefore == pauseForOtherAudio) {
			// Only the playhead moved: the session's own copy advances while it plays, so the
			// state alone needs the new position. No metadata, no notification, no new bitmap.
			session.setPlaybackState(playbackState(heard, position));
			return;
		}

		wantsPlay = wants;
		audible = heard;
		if (heard && pauseForOtherAudio) {
			startVolumeWatch();
		} else {
			stopVolumeWatch();
		}
		loadArt(cover);
		reportedTitle = title;
		reportedArtist = artist;
		reportedAlbum = album;
		reportedDuration = duration;

		MediaMetadata.Builder metadata = new MediaMetadata.Builder()
			.putString(MediaMetadata.METADATA_KEY_TITLE, title)
			.putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
			.putString(MediaMetadata.METADATA_KEY_ALBUM, album)
			.putLong(MediaMetadata.METADATA_KEY_DURATION, duration);
		if (art != null) metadata.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, art);
		session.setMetadata(metadata.build());

		session.setPlaybackState(playbackState(heard, position));
		if (!active) {
			session.setActive(true);
			active = true;
		}

		Notification.Builder builder = Build.VERSION.SDK_INT >= 26
			? new Notification.Builder(context, CHANNEL)
			: new Notification.Builder(context);
		builder
			.setSmallIcon(mark)
			.setContentTitle(title)
			.setContentText(artist)
			.setSubText(album)
			.setLargeIcon(art)
			.setVisibility(Notification.VISIBILITY_PUBLIC)
			.setShowWhen(false)
			.setOnlyAlertOnce(true)
			// Swiping a paused player away is the same thing the X says: nothing is listening any
			// more, so beat goes. A playing one is not dismissible on Android 13 and later, and the
			// pause it sent before that only stops the sound.
			.setDeleteIntent(heard ? control(STOP) : control(CLOSE))
			.addAction(new Notification.Action.Builder(android.R.drawable.ic_media_previous, "Previous", control(PREVIOUS)).build())
			.addAction(heard
				? new Notification.Action.Builder(android.R.drawable.ic_media_pause, "Pause", control(PAUSE)).build()
				: new Notification.Action.Builder(android.R.drawable.ic_media_play, "Play", control(PLAY)).build())
			.addAction(new Notification.Action.Builder(android.R.drawable.ic_media_next, "Next", control(NEXT)).build())
			// The fourth button older Android draws in the expanded notification. Android 13 and
			// later ignore it and draw the X from the session's state instead. The compact view is
			// still the three transport controls.
			.addAction(new Notification.Action.Builder(android.R.drawable.ic_menu_close_clear_cancel, "Close", control(CLOSE)).build())
			.setStyle(new Notification.MediaStyle()
				.setMediaSession(session.getSessionToken())
				.setShowActionsInCompactView(0, 1, 2));
		if (open != null) builder.setContentIntent(open);
		Notification shown = builder.build();
		shownNotification = shown;
		notifications.notify(NOTIFICATION, shown);
		// The foreground service and focus follow play intent, not the audible snapshot: loading,
		// buffering, seeking and a transient focus pause keep them. The service comes up first,
		// since Android 15 refuses a focus request from a background app without it.
		boolean keep = wantsPlay || pausedByFocus || transientPause;
		if (keep) {
			boolean accepted = PlaybackService.hold(context, shown);
			if (!pauseForOtherAudio) {
				cancelRetry();
				abandonFocus();
			} else if (wantsPlay) {
				if (accepted && PlaybackService.isRunning()) {
					if (!focusHeld && !focusDelayed) requestFocus();
					if (!focusHeld && !focusDelayed) scheduleRetry(RETRY_MS);
				} else {
					scheduleRetry(accepted ? RETRY_START_MS : RETRY_MS);
				}
			} else {
				cancelRetry();
			}
		} else {
			cancelRetry();
			abandonFocus();
			PlaybackService.release();
		}
	}

	/** The session's view of playback, at `position` milliseconds. */
	private PlaybackState playbackState(boolean plays, long position) {
		// Android 13 and later draw the shade's player from this, not from the notification's
		// buttons: a custom action is the only way to put an X among its controls. The icon is a
		// resource id, which the system resolves and tints with the other buttons.
		return new PlaybackState.Builder()
			.setActions(ACTIONS)
			.setState(plays ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
				position, plays ? 1f : 0f, SystemClock.elapsedRealtime())
			.addCustomAction(ACTION_CLOSE, "Close", android.R.drawable.ic_menu_close_clear_cancel)
			.build();
	}

	@Override
	public void onCustomAction(String action, Bundle extras) {
		if (ACTION_CLOSE.equals(action)) commands.add(CLOSE);
	}

	/**
	 * Drops the notification, the foreground service and the session for good. Lua asks for this
	 * before the process leaves: a report posted to the main thread would still be waiting when the
	 * loop returns and `os.exit` ends the process, and the notification would be left behind.
	 *
	 * The teardown happens on the main thread, where the notification and the service belong; the
	 * caller waits for it, up to a second, so nothing outlives the call.
	 */
	@Override
	public void run() {
		if (Looper.myLooper() == Looper.getMainLooper()) {
			shutDown();
			return;
		}
		CountDownLatch done = new CountDownLatch(1);
		main.post(() -> {
			try {
				shutDown();
			} finally {
				done.countDown();
			}
		});
		try {
			done.await(1, TimeUnit.SECONDS);
		} catch (InterruptedException interrupted) {
			Thread.currentThread().interrupt();
		}
	}

	/** The end of this bridge's time as the phone's player. Runs on the main thread. */
	private void shutDown() {
		if (session == null) return;
		wantsPlay = false;
		audible = false;
		active = false;
		pausedByFocus = false;
		transientPause = false;
		shownNotification = null;
		cancelRetry();
		stopVolumeWatch();
		abandonFocus();
		PlaybackService.stop();
		notifications.cancel(NOTIFICATION);
		// Released rather than made inactive: the controls must not come back for a session whose
		// app is on its way out. The session is forgotten, so a report still posted does nothing.
		MediaSession closing = session;
		session = null;
		closing.setActive(false);
		closing.release();
		artPath = null;
		art = null;
		reportedTitle = null;
		reportedArtist = null;
		reportedAlbum = null;
		reportedDuration = 0;
	}

	/** Retries bringing up the foreground service and then acquiring focus while it is wanted. */
	private void scheduleRetry(long delay) {
		if (retryScheduled) main.removeCallbacks(retryTask);
		retryScheduled = true;
		main.postDelayed(retryTask, delay);
	}

	private void cancelRetry() {
		if (!retryScheduled) return;
		retryScheduled = false;
		main.removeCallbacks(retryTask);
	}

	private void retry() {
		retryScheduled = false;
		if (session == null || context == null) return;
		if (!pauseForOtherAudio || !wantsPlay || pausedByFocus) return;
		if (!PlaybackService.isRunning()) {
			if (shownNotification == null) return;
			boolean accepted = PlaybackService.hold(context, shownNotification);
			scheduleRetry(accepted ? RETRY_START_MS : RETRY_MS);
			return;
		}
		if (!focusHeld && !focusDelayed) {
			requestFocus();
			if (!focusHeld && !focusDelayed) scheduleRetry(RETRY_MS);
		}
	}

	private void requestFocus() {
		if (audio == null || focusHeld || focusDelayed || !pauseForOtherAudio) return;
		int result;
		if (Build.VERSION.SDK_INT >= 26 && focusRequest != null) {
			result = audio.requestAudioFocus(focusRequest);
		} else {
			result = audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN);
		}
		if (result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
			focusHeld = true;
			focusDelayed = false;
		} else if (result == AudioManager.AUDIOFOCUS_REQUEST_DELAYED) {
			focusHeld = false;
			focusDelayed = true;
			// A delayed request is not focus yet: hold playback until the gain callback arrives.
			if (wantsPlay && !pausedByFocus) {
				pausedByFocus = true;
				commands.add(FOCUS_PAUSE);
			}
		} else {
			focusHeld = false;
			focusDelayed = false;
		}
	}

	private void abandonFocus() {
		boolean held = focusHeld || focusDelayed;
		focusHeld = false;
		focusDelayed = false;
		if (audio == null || !held) return;
		if (Build.VERSION.SDK_INT >= 26 && focusRequest != null) {
			audio.abandonAudioFocusRequest(focusRequest);
		} else {
			audio.abandonAudioFocus(focusListener);
		}
	}

	/** What the system says about focus. The queue carries it to Lua, which owns playback. */
	private void onFocusChange(int change) {
		if (!pauseForOtherAudio) return;
		switch (change) {
			case AudioManager.AUDIOFOCUS_LOSS:
				// Gone for good: pause and do not ask again until the listener starts playback.
				focusHeld = false;
				focusDelayed = false;
				pausedByFocus = false;
				transientPause = false;
				commands.add(FOCUS_LOSS);
				break;
			case AudioManager.AUDIOFOCUS_LOSS_TRANSIENT:
				// A call, navigation or a notification: pause, but hold the focus request so the
				// gain that follows can resume it. A duplicate loss keeps the same pause.
				if (!pausedByFocus && !transientPause) {
					pausedByFocus = true;
					commands.add(FOCUS_PAUSE);
				}
				transientPause = true;
				break;
			case AudioManager.AUDIOFOCUS_GAIN:
				boolean delayed = focusDelayed;
				focusDelayed = false;
				if (delayed) focusHeld = true;
				boolean resume = (delayed || pausedByFocus || transientPause) && focusHeld;
				transientPause = false;
				if (resume) commands.add(FOCUS_RESUME);
				if (!wantsPlay && !pausedByFocus) {
					cancelRetry();
					abandonFocus();
					if (PlaybackService.isRunning()) PlaybackService.release();
				}
				break;
			default:
				// AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK: the system lowers this stream itself on API
				// 26 and later, so nothing here changes the volume. Before 26 it keeps playing.
				break;
		}
	}

	private void startVolumeWatch() {
		if (watchingVolume || audio == null || context == null) return;
		watchingVolume = true;
		// Starting at zero is not a fall to zero: only a drop while playing pauses.
		lastVolume = audio.getStreamVolume(AudioManager.STREAM_MUSIC);
		// VOLUME_CHANGED_ACTION is a hidden platform constant, so it is spelled out here rather
		// than named; android.jar has no symbol for it.
		IntentFilter filter = new IntentFilter("android.media.VOLUME_CHANGED_ACTION");
		if (Build.VERSION.SDK_INT >= 33) {
			// VOLUME_CHANGED_ACTION is a system broadcast, which NOT_EXPORTED would not deliver.
			context.registerReceiver(volumeReceiver, filter, Context.RECEIVER_EXPORTED);
		} else {
			context.registerReceiver(volumeReceiver, filter);
		}
	}

	private void stopVolumeWatch() {
		if (!watchingVolume) return;
		watchingVolume = false;
		try {
			context.unregisterReceiver(volumeReceiver);
		} catch (IllegalArgumentException alreadyGone) {
			// Not registered any more; nothing to take down.
		}
	}

	private PendingIntent control(int command) {
		Intent intent = new Intent(ACTION).setPackage(context.getPackageName()).putExtra("command", command);
		return PendingIntent.getBroadcast(context, command, intent,
			PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
	}

	/** A cover at most 512 pixels across, decoded once per picture. */
	private void loadArt(String path) {
		if (path == null || path.isEmpty()) {
			artPath = null;
			art = null;
			return;
		}
		if (path.equals(artPath)) return;
		artPath = path;
		BitmapFactory.Options bounds = new BitmapFactory.Options();
		bounds.inJustDecodeBounds = true;
		BitmapFactory.decodeFile(path, bounds);
		BitmapFactory.Options options = new BitmapFactory.Options();
		int side = Math.max(bounds.outWidth, bounds.outHeight);
		options.inSampleSize = 1;
		while (side / (options.inSampleSize * 2) >= 512) options.inSampleSize *= 2;
		art = BitmapFactory.decodeFile(path, options);
	}

	@Override
	public void onPlay() { commands.add(PLAY); }

	@Override
	public void onPause() { commands.add(PAUSE); }

	@Override
	public void onSkipToNext() { commands.add(NEXT); }

	@Override
	public void onSkipToPrevious() { commands.add(PREVIOUS); }

	@Override
	public void onStop() { commands.add(STOP); }

	@Override
	public void onSeekTo(long position) {
		commands.add(-2 - (int) Math.min(Integer.MAX_VALUE - 2, Math.max(0, position)));
	}
}
