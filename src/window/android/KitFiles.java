// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
package org.zui.kit;

import android.Manifest;
import android.app.Activity;
import android.content.ContentResolver;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.FileObserver;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;

final class KitFiles {
    private static final int FILES = 1;
    private static final int FOLDER = 2;
    private static final int SAVE = 3;
    private static final int LINK = 4;
    private static final String AUDIO = Build.VERSION.SDK_INT >= 33
        ? Manifest.permission.READ_MEDIA_AUDIO : Manifest.permission.READ_EXTERNAL_STORAGE;
    private final KitActivity kit;
    private final ContentResolver resolver;
    private String name = "";
    private FileObserver saving;

    KitFiles(KitActivity kit) {
        this.kit = kit;
        resolver = kit.getContentResolver();
    }

    void ask(int kind, String text) {
        name = text;
        if ((kind == FILES || kind == FOLDER) && !reads()) {
            kit.requestPermissions(new String[] {AUDIO}, kind);
        } else {
            open(kind);
        }
    }

    void answered(int kind) {
        if (kind == FOLDER && !reads()) {
            kit.refused(false);
        } else {
            open(kind);
        }
    }

    private boolean reads() {
        return kit.checkSelfPermission(AUDIO) == PackageManager.PERMISSION_GRANTED;
    }

    private void open(int kind) {
        Intent intent;
        if (kind == LINK) {
            intent = new Intent(Intent.ACTION_VIEW, Uri.parse(name));
        } else if (kind == FOLDER) {
            intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
        } else {
            intent = new Intent(kind == SAVE ? Intent.ACTION_CREATE_DOCUMENT
                : Intent.ACTION_OPEN_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
            intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, kind == FILES);
            if (kind == SAVE) intent.putExtra(Intent.EXTRA_TITLE, name);
        }
        try {
            if (kind == LINK) {
                kit.startActivity(intent);
            } else {
                kit.startActivityForResult(intent, kind);
            }
        } catch (RuntimeException refusal) {
            kit.refused(kind == LINK);
        }
    }

    void result(int kind, int code, Intent data) {
        if (code != Activity.RESULT_OK || data == null) {
            kit.picked(new byte[0]);
            return;
        }
        List<Uri> uris = new ArrayList<>();
        if (data.getClipData() == null) {
            uris.add(data.getData());
        } else {
            for (int at = 0; at < data.getClipData().getItemCount(); at++) {
                uris.add(data.getClipData().getItemAt(at).getUri());
            }
        }
        new Thread(() -> {
            try {
                List<String> paths = new ArrayList<>();
                for (Uri uri : uris) paths.add(take(kind, uri).getPath());
                kit.picked(String.join("\n", paths).getBytes(StandardCharsets.UTF_8));
            } catch (IOException | RuntimeException refusal) {
                kit.refused(false);
            }
        }).start();
    }

    private File take(int kind, Uri uri) throws IOException {
        if (kind == SAVE) return save(uri);
        if (kind == FOLDER) {
            int read = Intent.FLAG_GRANT_READ_URI_PERMISSION;
            resolver.takePersistableUriPermission(uri, read);
            File folder = direct(uri, DocumentsContract.getTreeDocumentId(uri));
            if (folder.canRead()) return folder;
            throw new IOException("no direct path");
        }
        try {
            File file = direct(uri, DocumentsContract.getDocumentId(uri));
            new FileInputStream(file).close();
            return file;
        } catch (IOException refusal) {
            return copy(uri);
        }
    }

    private static File direct(Uri uri, String id) throws IOException {
        int colon = id.indexOf(':');
        if (colon < 0 || !"com.android.externalstorage.documents".equals(uri.getAuthority())) {
            throw new IOException("no direct path");
        }
        String root = id.substring(0, colon);
        File base = root.equals("primary") ? Environment.getExternalStorageDirectory()
            : new File("/storage", root);
        return new File(base, id.substring(colon + 1));
    }

    private File place(Uri uri) throws IOException {
        File folder = new File(kit.getFilesDir(), "picked/" + Integer.toHexString(uri.hashCode()));
        Files.createDirectories(folder.toPath());
        return folder;
    }

    private File copy(Uri uri) throws IOException {
        String title = "file";
        String[] wanted = {OpenableColumns.DISPLAY_NAME};
        try (Cursor row = resolver.query(uri, wanted, null, null, null)) {
            if (row != null && row.moveToFirst()) title = row.getString(0);
        }
        File made = new File(place(uri), new File(title).getName());
        try (InputStream from = resolver.openInputStream(uri)) {
            Files.copy(from, made.toPath(), StandardCopyOption.REPLACE_EXISTING);
        }
        return made;
    }

    private File save(Uri uri) throws IOException {
        File folder = place(uri);
        File made = new File(folder, new File(name).getName());
        saving = new FileObserver(folder, FileObserver.MOVED_TO) {
            @Override
            public void onEvent(int event, String path) {
                if (!made.getName().equals(path)) return;
                stopWatching();
                try (OutputStream to = resolver.openOutputStream(uri, "wt")) {
                    Files.copy(made.toPath(), to);
                    Files.delete(made.toPath());
                } catch (IOException | RuntimeException refusal) {
                    kit.refused(false);
                }
            }
        };
        saving.startWatching();
        return made;
    }
}
