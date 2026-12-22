package beat;

import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.provider.DocumentsContract.Root;
import android.provider.DocumentsProvider;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * The plugins folder, shown to the phone's Files app. The folder is in the app's private storage --
 * the only place Android loads a plugin's native library from -- so no file manager can reach it by
 * its path. The Files app asks this provider instead, and lists, adds and deletes plugins through it.
 *
 * Only the plugins folder is offered, never the config folder around it, which holds account keys.
 * Android gives access to it only through the system's own file UI (MANAGE_DOCUMENTS in the
 * manifest). It can be asked while beat's Lua is not running, so it works the folder out for itself:
 * beat's config folder is under the app's files directory (see src/paths.lua).
 *
 * A document's id is its path from the config folder: "plugins", "plugins/name.lua".
 */
public final class PluginsProvider extends DocumentsProvider {
	private static final String ROOT = "plugins";
	private static final String[] ROOT_COLUMNS = {
		Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_TITLE, Root.COLUMN_SUMMARY,
		Root.COLUMN_FLAGS, Root.COLUMN_ICON
	};
	private static final String[] DOCUMENT_COLUMNS = {
		Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
		Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS
	};

	private File config;

	@Override
	public boolean onCreate() {
		config = new File(getContext().getFilesDir(), ".config/beat");
		return true;
	}

	@Override
	public Cursor queryRoots(String[] projection) {
		Context context = getContext();
		new File(config, ROOT).mkdirs();
		MatrixCursor roots = new MatrixCursor(projection != null ? projection : ROOT_COLUMNS);
		roots.newRow()
			.add(Root.COLUMN_ROOT_ID, ROOT)
			.add(Root.COLUMN_DOCUMENT_ID, ROOT)
			.add(Root.COLUMN_TITLE, context.getApplicationInfo().loadLabel(context.getPackageManager()))
			.add(Root.COLUMN_SUMMARY, "Plugins")
			.add(Root.COLUMN_FLAGS, Root.FLAG_LOCAL_ONLY | Root.FLAG_SUPPORTS_CREATE | Root.FLAG_SUPPORTS_IS_CHILD)
			.add(Root.COLUMN_ICON, context.getApplicationInfo().icon);
		return roots;
	}

	@Override
	public Cursor queryDocument(String id, String[] projection) throws FileNotFoundException {
		MatrixCursor documents = new MatrixCursor(projection != null ? projection : DOCUMENT_COLUMNS);
		describe(documents, id, find(id));
		return documents;
	}

	@Override
	public Cursor queryChildDocuments(String parent, String[] projection, String order) throws FileNotFoundException {
		MatrixCursor documents = new MatrixCursor(projection != null ? projection : DOCUMENT_COLUMNS);
		File[] children = find(parent).listFiles();
		if (children != null) {
			for (File child : children) {
				// Dot files are what beat unpacks beside a plugin, not something to manage.
				if (!child.getName().startsWith(".")) describe(documents, parent + "/" + child.getName(), child);
			}
		}
		documents.setNotificationUri(getContext().getContentResolver(), childrenOf(parent));
		return documents;
	}

	@Override
	public boolean isChildDocument(String parent, String id) {
		return id.startsWith(parent + "/");
	}

	@Override
	public DocumentsContract.Path findDocumentPath(String parent, String id) throws FileNotFoundException {
		find(id);
		List<String> steps = new ArrayList<>();
		String stop = parent != null ? parent : ROOT;
		for (String at = id; ; at = at.substring(0, at.lastIndexOf('/'))) {
			steps.add(at);
			if (at.equals(stop) || at.indexOf('/') < 0) break;
		}
		Collections.reverse(steps);
		return new DocumentsContract.Path(parent == null ? ROOT : null, steps);
	}

	@Override
	public ParcelFileDescriptor openDocument(String id, String mode, CancellationSignal signal) throws FileNotFoundException {
		return ParcelFileDescriptor.open(find(id), ParcelFileDescriptor.parseMode(mode));
	}

	@Override
	public String createDocument(String parent, String type, String name) throws FileNotFoundException {
		find(parent);
		String clean = name.replace('/', '_');
		boolean directory = Document.MIME_TYPE_DIR.equals(type);
		int dot = clean.lastIndexOf('.');
		String stem = dot > 0 ? clean.substring(0, dot) : clean;
		String extension = dot > 0 ? clean.substring(dot) : "";
		String id = parent + "/" + clean;
		try {
			// A taken name gets a number, as every other place in the Files app gives one.
			for (int copy = 1; ; copy++) {
				File made = locate(id);
				if (directory ? made.mkdir() : made.createNewFile()) break;
				if (!made.exists()) throw new IOException(clean);
				id = parent + "/" + stem + " (" + copy + ")" + extension;
			}
		} catch (IOException failure) {
			throw new FileNotFoundException("could not create " + failure.getMessage());
		}
		changed(parent);
		return id;
	}

	@Override
	public void deleteDocument(String id) throws FileNotFoundException {
		File file = find(id);
		if (id.equals(ROOT) || !delete(file)) throw new FileNotFoundException("could not delete " + id);
		revokeDocumentPermission(id);
		changed(id.substring(0, id.lastIndexOf('/')));
	}

	private static boolean delete(File file) {
		File[] children = file.listFiles();
		if (children != null) for (File child : children) if (!delete(child)) return false;
		return file.delete();
	}

	private File find(String id) throws FileNotFoundException {
		File file = locate(id);
		if (id.equals(ROOT)) file.mkdirs();
		if (!file.exists()) throw new FileNotFoundException(id);
		return file;
	}

	/** The file an id names, refused when it is not inside the plugins folder. */
	private File locate(String id) throws FileNotFoundException {
		try {
			File root = new File(config, ROOT).getCanonicalFile();
			File file = new File(config, id).getCanonicalFile();
			if (file.equals(root) || file.getPath().startsWith(root.getPath() + "/")) return file;
		} catch (IOException failure) {
			throw new FileNotFoundException(id);
		}
		throw new FileNotFoundException(id);
	}

	private void describe(MatrixCursor into, String id, File file) {
		boolean directory = file.isDirectory();
		int flags = directory ? Document.FLAG_DIR_SUPPORTS_CREATE : Document.FLAG_SUPPORTS_WRITE;
		if (!id.equals(ROOT)) flags |= Document.FLAG_SUPPORTS_DELETE;
		into.newRow()
			.add(Document.COLUMN_DOCUMENT_ID, id)
			.add(Document.COLUMN_DISPLAY_NAME, id.equals(ROOT) ? "Plugins" : file.getName())
			// Plain bytes keeps the name as it is: the Files app adds an extension to a type it knows.
			.add(Document.COLUMN_MIME_TYPE, directory ? Document.MIME_TYPE_DIR : "application/octet-stream")
			.add(Document.COLUMN_SIZE, directory ? null : file.length())
			.add(Document.COLUMN_LAST_MODIFIED, file.lastModified())
			.add(Document.COLUMN_FLAGS, flags);
	}

	private Uri childrenOf(String id) {
		return DocumentsContract.buildChildDocumentsUri(getContext().getPackageName() + ".documents", id);
	}

	private void changed(String folder) {
		getContext().getContentResolver().notifyChange(childrenOf(folder), null);
	}
}
