package beat;

import android.app.Activity;
import android.app.Fragment;
import android.app.FragmentManager;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.function.Consumer;
import java.util.function.Supplier;

/**
 * Files a person keeps outside the app: a backup saved where the Files app shows it, and a backup,
 * plugin, theme, cover or equalizer profile picked from anywhere the system's document picker reaches.
 *
 * Scoped storage lets an app write into the shared Download folder only through MediaStore, and
 * read a file it did not create itself -- a backup from an install that is gone, or one copied in
 * from a computer -- only through a document the person picked. So a save goes through
 * MediaStore.Downloads, and an open asks the system picker and copies the picked document into the
 * app's cache, where Lua reads it as an ordinary file. Android before 10 has no MediaStore.Downloads;
 * there a save asks the picker where to create the document instead.
 *
 * A NativeActivity is never told an activity result, so the picker is started from a fragment
 * with no view, which is. Lua reaches this class through framework interfaces, as it does
 * TextInput: `accept` takes the activity once and then a command ("open", or "save" with the
 * file and the name it is saved under on the next lines), and `get` hands back one answer: "opened"
 * and a path, "saved" and where, "cancelled", or "error" and why.
 */
public final class Documents implements Consumer<Object>, Supplier<String> {
	private static final int OPEN = 1;
	private static final int CREATE = 2;
	private static final String TAG = "beat.Documents";

	/** The instance Lua holds: the fragment Android may make again finds it here. */
	private static volatile Documents current;

	private final ConcurrentLinkedQueue<String> answers = new ConcurrentLinkedQueue<>();
	private Activity activity;
	/** The file a save on Android before 10 copies once the picker has said where. */
	private volatile String pendingSource;

	public Documents() {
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
		if (parts[0].equals("open")) {
			Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
			intent.addCategory(Intent.CATEGORY_OPENABLE);
			// Files apps name a zip by more than one type, have none for a Lua file, and one copied
			// from a computer can be plain bytes: anything is offered, and the app checks what it
			// was given.
			intent.setType("*/*");
			ask(intent, OPEN);
		} else if (parts[0].equals("save") && parts.length >= 3) {
			save(parts[1], parts[2]);
		}
	}

	@Override
	public String get() {
		return answers.poll();
	}

	private void answer(String value) {
		answers.add(value);
	}

	private void save(String source, String name) {
		if (Build.VERSION.SDK_INT >= 29) {
			new Thread(() -> answer(Downloads.save(activity, source, name)), "beat-backup-save").start();
			return;
		}
		pendingSource = source;
		Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
		intent.addCategory(Intent.CATEGORY_OPENABLE);
		intent.setType("application/zip");
		intent.putExtra(Intent.EXTRA_TITLE, name);
		ask(intent, CREATE);
	}

	/** Starts the picker from a fragment of its own, on the UI thread the fragment manager wants. */
	@SuppressWarnings("deprecation")
	private void ask(Intent intent, int request) {
		final Activity owner = activity;
		owner.runOnUiThread(() -> {
			try {
				Asker asker = new Asker();
				Bundle args = new Bundle();
				args.putParcelable("intent", intent);
				args.putInt("request", request);
				asker.setArguments(args);
				FragmentManager manager = owner.getFragmentManager();
				manager.beginTransaction().add(asker, TAG).commitAllowingStateLoss();
			} catch (RuntimeException failure) {
				answer("error\n" + failure);
			}
		});
	}

	/** What the picker answered, copied on a thread of its own: a document can be on a slow provider. */
	private void delivered(int request, int result, Intent data) {
		Uri uri = data != null ? data.getData() : null;
		if (result != Activity.RESULT_OK || uri == null) {
			answer("cancelled");
			return;
		}
		final ContentResolver resolver = activity.getContentResolver();
		final File cache = activity.getCacheDir();
		final String source = pendingSource;
		pendingSource = null;
		new Thread(() -> {
			try {
				if (request == OPEN) {
					File out = emptied(new File(cache, "beat-import"), nameOf(resolver, uri));
					try (InputStream in = resolver.openInputStream(uri); OutputStream copy = new FileOutputStream(out)) {
						if (in == null) throw new IOException("the document could not be opened");
						pipe(in, copy);
					}
					answer("opened\n" + out.getAbsolutePath());
				} else {
					try (InputStream in = new FileInputStream(source); OutputStream copy = resolver.openOutputStream(uri)) {
						if (copy == null) throw new IOException("the document could not be written");
						pipe(in, copy);
					}
					answer("saved\nthe chosen folder");
				}
			} catch (IOException | RuntimeException failure) {
				answer("error\n" + failure.getMessage());
			}
		}, "beat-document-copy").start();
	}

	/** The name the document goes by, which is what a plugin or theme is installed as. */
	private static String nameOf(ContentResolver resolver, Uri uri) {
		String name = null;
		try (Cursor cursor = resolver.query(uri, new String[] { OpenableColumns.DISPLAY_NAME }, null, null, null)) {
			if (cursor != null && cursor.moveToFirst()) name = cursor.getString(0);
		}
		if (name == null) name = uri.getLastPathSegment();
		if (name == null) return "document";
		// The provider is another app, so its name is kept from being a path.
		name = name.replaceAll("[/\\\\\\p{Cntrl}]", "_");
		return name.isEmpty() || name.equals(".") || name.equals("..") ? "document" : name;
	}

	/** A file in a folder that holds one import at a time: the last one has been read by now. */
	private static File emptied(File folder, String name) throws IOException {
		File[] old = folder.listFiles();
		if (old != null) for (File file : old) file.delete();
		if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException("the cache could not be written");
		return new File(folder, name);
	}

	static void pipe(InputStream in, OutputStream out) throws IOException {
		byte[] buffer = new byte[65536];
		int read;
		while ((read = in.read(buffer)) > 0) out.write(buffer, 0, read);
	}

	/** MediaStore.Downloads, which arrived in Android 10: kept apart so older Android never loads it. */
	private static final class Downloads {
		static String save(Activity activity, String source, String name) {
			ContentResolver resolver = activity.getContentResolver();
			ContentValues values = new ContentValues();
			values.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
			values.put(MediaStore.MediaColumns.MIME_TYPE, "application/zip");
			values.put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/");
			values.put(MediaStore.MediaColumns.IS_PENDING, 1);
			Uri uri = null;
			try {
				uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
				if (uri == null) return "error\nthe Download folder refused the file";
				try (InputStream in = new FileInputStream(source); OutputStream out = resolver.openOutputStream(uri)) {
					if (out == null) throw new IOException("the Download folder could not be written");
					pipe(in, out);
				}
				ContentValues done = new ContentValues();
				done.put(MediaStore.MediaColumns.IS_PENDING, 0);
				resolver.update(uri, done, null, null);
				// MediaStore renames a file whose name is taken; the toast says the name it got.
				String saved = name;
				try (Cursor cursor = resolver.query(uri, new String[] { MediaStore.MediaColumns.DISPLAY_NAME }, null, null, null)) {
					if (cursor != null && cursor.moveToFirst()) saved = cursor.getString(0);
				}
				return "saved\nDownload/" + saved;
			} catch (IOException | RuntimeException failure) {
				if (uri != null) resolver.delete(uri, null, null);
				return "error\n" + failure.getMessage();
			}
		}
	}

	/**
	 * The fragment that starts the picker and hears its answer. Android makes it again by name if
	 * the activity is recreated while the picker is open, so it keeps nothing but its arguments and
	 * reports to whichever instance Lua holds.
	 */
	@SuppressWarnings("deprecation")
	public static final class Asker extends Fragment {
		public Asker() {
		}

		@Override
		public void onCreate(Bundle state) {
			super.onCreate(state);
			if (state != null) return; // Recreated: the picker is already open
			Bundle args = getArguments();
			Intent intent = args.getParcelable("intent");
			try {
				startActivityForResult(intent, args.getInt("request"));
			} catch (RuntimeException failure) {
				Documents owner = current;
				if (owner != null) owner.answer("error\nno document picker is available");
				leave();
			}
		}

		@Override
		public void onActivityResult(int request, int result, Intent data) {
			Documents owner = current;
			if (owner != null) owner.delivered(request, result, data);
			leave();
		}

		private void leave() {
			FragmentManager manager = getFragmentManager();
			if (manager != null) manager.beginTransaction().remove(this).commitAllowingStateLoss();
		}
	}
}
