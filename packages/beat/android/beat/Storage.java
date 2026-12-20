package beat;

import android.app.Activity;
import android.app.Fragment;
import android.app.FragmentManager;
import android.app.PendingIntent;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.database.Cursor;
import android.media.MediaScannerConnection;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.MediaStore;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import java.util.function.Supplier;

/**
 * Deleting or rewriting music files another app put in the shared Music folder.
 *
 * Scoped storage (Android 11 and later) lets an app delete or change a shared file only if it
 * created it; anything else -- a file copied from a computer, one another app downloaded, one an
 * earlier install of beat made -- is refused. MediaStore lets the person allow that for a set of
 * files at once: `createDeleteRequest` shows one system prompt and, once allowed, deletes the files
 * itself; `createWriteRequest` shows one and, once allowed, the app may open the files for writing
 * through their ordinary paths, which the FUSE layer over shared storage honours.
 *
 * Lua reaches this class the way it does Documents: `accept` takes the activity once and then a
 * command, "delete" or "write" with one path per line after it, and `get` hands back the answer:
 * "approved" (for a delete, followed by any path that is somehow still there), "denied",
 * "unsupported" before Android 11, or "error" and why. The files are looked up and the request
 * made on a thread of its own: a file MediaStore has not indexed yet is scanned first, which takes
 * a moment.
 */
public final class Storage implements Consumer<Object>, Supplier<String> {
	private static final int REQUEST = 1;
	private static final String TAG = "beat.Storage";
	private static final long SCAN_SECONDS = 15;

	/** The instance Lua holds: the fragment Android may make again finds it here. */
	private static volatile Storage current;

	private final ConcurrentLinkedQueue<String> answers = new ConcurrentLinkedQueue<>();
	private Activity activity;
	/** The files of the request on screen, so a delete can say which of them are still there. */
	private volatile String[] pending;
	private volatile boolean deleting;

	public Storage() {
		current = this;
	}

	@Override
	public void accept(Object value) {
		if (value instanceof Activity) {
			activity = (Activity) value;
			return;
		}
		if (!(value instanceof String) || activity == null) return;
		String[] parts = ((String) value).split("\n", -1);
		boolean delete = parts[0].equals("delete");
		if (!delete && !parts[0].equals("write")) return;
		if (Build.VERSION.SDK_INT < 30) {
			answer("unsupported");
			return;
		}
		List<String> files = new ArrayList<>();
		for (int at = 1; at < parts.length; at++) {
			if (!parts[at].isEmpty()) files.add(parts[at]);
		}
		final String[] paths = files.toArray(new String[0]);
		new Thread(() -> request(delete, paths), "beat-storage-request").start();
	}

	@Override
	public String get() {
		return answers.poll();
	}

	private void answer(String value) {
		answers.add(value);
	}

	private void request(boolean delete, String[] paths) {
		try {
			ContentResolver resolver = activity.getContentResolver();
			List<Uri> uris = new ArrayList<>();
			List<String> unknown = new ArrayList<>();
			for (String file : paths) {
				// Gone since it was refused: nothing left to ask about.
				if (!new File(file).exists()) continue;
				Uri uri = find(resolver, file);
				if (uri != null) {
					uris.add(uri);
				} else {
					unknown.add(file);
				}
			}
			if (!unknown.isEmpty()) {
				Uri[] scanned = scan(activity, unknown.toArray(new String[0]));
				for (int at = 0; at < scanned.length; at++) {
					if (scanned[at] == null) {
						answer("error\nAndroid does not know " + new File(unknown.get(at)).getName());
						return;
					}
					uris.add(scanned[at]);
				}
			}
			if (uris.isEmpty()) {
				answer("approved");
				return;
			}
			PendingIntent intent = Requests.make(resolver, uris, delete);
			pending = paths;
			deleting = delete;
			ask(intent.getIntentSender());
		} catch (RuntimeException failure) {
			answer("error\n" + failure.getMessage());
		}
	}

	/** The file's item in MediaStore: as audio where it is one, so the prompt shows a song. */
	private static Uri find(ContentResolver resolver, String file) {
		Uri audio = lookUp(resolver, MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL), file, true);
		if (audio != null) return audio;
		return lookUp(resolver, MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL), file, false);
	}

	@SuppressWarnings("deprecation")
	private static Uri lookUp(ContentResolver resolver, Uri collection, String file, boolean audio) {
		String[] columns = { MediaStore.MediaColumns._ID, MediaStore.MediaColumns.VOLUME_NAME };
		try (Cursor cursor = resolver.query(collection, columns, MediaStore.MediaColumns.DATA + "=?", new String[] { file }, null)) {
			if (cursor == null || !cursor.moveToFirst()) return null;
			long id = cursor.getLong(0);
			String volume = cursor.getString(1);
			if (volume == null) volume = MediaStore.VOLUME_EXTERNAL;
			Uri base = audio ? MediaStore.Audio.Media.getContentUri(volume) : MediaStore.Files.getContentUri(volume);
			return ContentUris.withAppendedId(base, id);
		}
	}

	/** Has MediaStore index files it has not seen yet, and answers their items (null where it could not). */
	private static Uri[] scan(Context context, String[] files) {
		final Uri[] found = new Uri[files.length];
		final CountDownLatch done = new CountDownLatch(files.length);
		MediaScannerConnection.scanFile(context, files, null, (file, uri) -> {
			for (int at = 0; at < files.length; at++) {
				if (files[at].equals(file)) found[at] = uri;
			}
			done.countDown();
		});
		try {
			done.await(SCAN_SECONDS, TimeUnit.SECONDS);
		} catch (InterruptedException interrupted) {
			Thread.currentThread().interrupt();
		}
		return found;
	}

	/** Starts the system prompt from a fragment of its own, on the UI thread the fragment manager wants. */
	@SuppressWarnings("deprecation")
	private void ask(IntentSender sender) {
		final Activity owner = activity;
		owner.runOnUiThread(() -> {
			try {
				Asker asker = new Asker();
				Bundle args = new Bundle();
				args.putParcelable("sender", sender);
				asker.setArguments(args);
				FragmentManager manager = owner.getFragmentManager();
				manager.beginTransaction().add(asker, TAG).commitAllowingStateLoss();
			} catch (RuntimeException failure) {
				answer("error\n" + failure);
			}
		});
	}

	private void delivered(int result) {
		String[] files = pending;
		pending = null;
		if (result != Activity.RESULT_OK) {
			answer("denied");
			return;
		}
		if (!deleting || files == null) {
			answer("approved");
			return;
		}
		StringBuilder text = new StringBuilder("approved");
		for (String file : files) {
			if (new File(file).exists()) text.append('\n').append(file);
		}
		answer(text.toString());
	}

	/** The MediaStore calls that arrived in Android 11: kept apart so older Android never loads them. */
	private static final class Requests {
		static PendingIntent make(ContentResolver resolver, List<Uri> uris, boolean delete) {
			return delete ? MediaStore.createDeleteRequest(resolver, uris) : MediaStore.createWriteRequest(resolver, uris);
		}
	}

	/**
	 * The fragment that shows the prompt and hears its answer. Android makes it again by name if
	 * the activity is recreated while the prompt is open, so it keeps nothing but its arguments and
	 * reports to whichever instance Lua holds.
	 */
	@SuppressWarnings("deprecation")
	public static final class Asker extends Fragment {
		public Asker() {
		}

		@Override
		public void onCreate(Bundle state) {
			super.onCreate(state);
			if (state != null) return; // Recreated: the prompt is already open
			IntentSender sender = getArguments().getParcelable("sender");
			try {
				startIntentSenderForResult(sender, REQUEST, null, 0, 0, 0, null);
			} catch (IntentSender.SendIntentException | RuntimeException failure) {
				Storage owner = current;
				if (owner != null) owner.answer("error\nthe permission prompt could not be shown");
				leave();
			}
		}

		@Override
		public void onActivityResult(int request, int result, Intent data) {
			Storage owner = current;
			if (owner != null) owner.delivered(result);
			leave();
		}

		private void leave() {
			FragmentManager manager = getFragmentManager();
			if (manager != null) manager.beginTransaction().remove(this).commitAllowingStateLoss();
		}
	}
}
