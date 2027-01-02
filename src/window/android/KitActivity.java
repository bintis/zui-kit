// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
package org.zui.kit;

import android.app.NativeActivity;
import android.content.Intent;
import android.content.res.Configuration;
import android.os.Build;
import android.os.Bundle;
import android.view.Display;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.ExtractedText;
import android.view.inputmethod.ExtractedTextRequest;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;
import android.window.OnBackInvokedDispatcher;

public class KitActivity extends NativeActivity {
    String before = "";
    String selected = "";
    String after = "";
    String composing = "";
    int type;
    int action;
    int shown;
    private Field field;
    private InputMethodManager manager;
    private KitFiles files;
    private boolean open;
    private int kind = -1;

    native void edit(int kind, String text, int a, int b);

    native void pull();

    native void back();

    native void keyboard(int bottom);

    native void density(int dpi);

    native void fastest(float hz);

    static native void power(int signal, boolean on);

    native void picked(byte[] paths);

    native void refused(boolean link);

    public void ask(int kind, String text) {
        runOnUiThread(() -> {
            if (kind == KitPower.LOCAL_NETWORK) KitPower.ask(this);
            else files.ask(kind, text);
        });
    }

    @Override
    protected void onActivityResult(int kind, int code, Intent data) {
        files.result(kind, code, data);
    }

    @Override
    public void onRequestPermissionsResult(int kind, String[] names, int[] answers) {
        if (kind != KitPower.LOCAL_NETWORK) files.answered(kind);
    }

    @Override
    protected void onResume() {
        super.onResume();
        KitPower.read(this);
    }

    @Override
    protected void onCreate(Bundle state) {
        files = new KitFiles(this);
        super.onCreate(state);
        density(getResources().getConfiguration().densityDpi);
        readModes();
        KitPower.watch(getApplicationContext());
        if (Build.VERSION.SDK_INT >= 33) {
            int priority = OnBackInvokedDispatcher.PRIORITY_DEFAULT;
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(priority, this::back);
        }
        manager = getSystemService(InputMethodManager.class);
        field = new Field(this);
        addContentView(field, new ViewGroup.LayoutParams(1, 1));
        getWindow().getDecorView().setOnApplyWindowInsetsListener((view, insets) -> {
            keyboard(insets.getInsets(WindowInsets.Type.ime()).bottom);
            return view.onApplyWindowInsets(insets);
        });
    }

    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        density(config.densityDpi);
        readModes();
    }

    private void readModes() {
        Display display = getDisplay();
        if (display == null) return;
        Display.Mode now = display.getMode();
        Display.Mode best = now;
        for (Display.Mode mode : display.getSupportedModes()) {
            boolean fits = mode.getPhysicalWidth() == now.getPhysicalWidth()
                && mode.getPhysicalHeight() == now.getPhysicalHeight();
            if (fits && mode.getRefreshRate() > best.getRefreshRate()) best = mode;
        }
        fastest(best.getRefreshRate());
        if (best == now || Build.VERSION.SDK_INT < 31) return;
        for (float rate : now.getAlternativeRefreshRates()) {
            if (rate >= best.getRefreshRate()) return;
        }
        WindowManager.LayoutParams params = getWindow().getAttributes();
        params.preferredDisplayModeId = best.getModeId();
        getWindow().setAttributes(params);
    }

    @Override
    public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        onLowMemory();
    }

    Class<?> media() {
        KitMedia.app = getApplicationContext();
        return KitMedia.class;
    }

    public void sync() {
        runOnUiThread(this::apply);
    }

    public void leave() {
        runOnUiThread(() -> moveTaskToBack(true));
    }

    private void apply() {
        pull();
        boolean want = shown != 0;
        int next = type * 256 + action;
        if (want && (!open || next != kind)) {
            field.requestFocus();
            manager.restartInput(field);
            manager.showSoftInput(field, 0);
        } else if (!want && open) {
            manager.hideSoftInputFromWindow(field.getWindowToken(), 0);
        } else if (want) {
            report();
        }
        open = want;
        kind = next;
    }

    int start() {
        return before.length() + composing.length();
    }

    int end() {
        return start() + selected.length();
    }

    String text() {
        return before + composing + selected + after;
    }

    void report() {
        int compose = composing.isEmpty() ? -1 : before.length();
        int composeEnd = composing.isEmpty() ? -1 : start();
        manager.updateSelection(field, start(), end(), compose, composeEnd);
    }

    static final class Field extends View {
        private final KitActivity kit;

        Field(KitActivity kit) {
            super(kit);
            this.kit = kit;
            setFocusable(true);
            setFocusableInTouchMode(true);
        }

        @Override
        public boolean onCheckIsTextEditor() {
            return true;
        }

        @Override
        public InputConnection onCreateInputConnection(EditorInfo info) {
            kit.pull();
            info.inputType = kit.type;
            info.imeOptions = kit.action | EditorInfo.IME_FLAG_NO_FULLSCREEN
                | EditorInfo.IME_FLAG_NO_EXTRACT_UI;
            info.initialSelStart = kit.start();
            info.initialSelEnd = kit.end();
            return new Connection(kit, this);
        }
    }

    static final class Connection extends BaseInputConnection {
        private final KitActivity kit;

        Connection(KitActivity kit, View view) {
            super(view, false);
            this.kit = kit;
        }

        private boolean send(int kind, CharSequence text, int a, int b) {
            kit.edit(kind, text == null ? null : text.toString(), a, b);
            kit.pull();
            kit.report();
            return true;
        }

        @Override
        public boolean setComposingText(CharSequence text, int position) {
            return send(0, text, 0, 0);
        }

        @Override
        public boolean commitText(CharSequence text, int position) {
            return send(1, text, 0, 0);
        }

        @Override
        public boolean finishComposingText() {
            return send(2, null, 0, 0);
        }

        @Override
        public boolean deleteSurroundingText(int before, int after) {
            return send(3, null, before, after);
        }

        @Override
        public boolean setComposingRegion(int start, int end) {
            return send(4, null, start, end);
        }

        @Override
        public CharSequence getTextBeforeCursor(int length, int flags) {
            kit.pull();
            String text = kit.before + kit.composing;
            return text.substring(Math.max(0, text.length() - length));
        }

        @Override
        public CharSequence getTextAfterCursor(int length, int flags) {
            kit.pull();
            return kit.after.substring(0, Math.min(length, kit.after.length()));
        }

        @Override
        public CharSequence getSelectedText(int flags) {
            kit.pull();
            return kit.selected.isEmpty() ? null : kit.selected;
        }

        @Override
        public ExtractedText getExtractedText(ExtractedTextRequest request, int flags) {
            kit.pull();
            ExtractedText out = new ExtractedText();
            out.text = kit.text();
            out.startOffset = 0;
            out.partialStartOffset = -1;
            out.partialEndOffset = -1;
            out.selectionStart = kit.start();
            out.selectionEnd = kit.end();
            return out;
        }
    }
}
