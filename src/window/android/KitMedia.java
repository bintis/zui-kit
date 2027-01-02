// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
package org.zui.kit;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ServiceInfo;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.drawable.Icon;
import android.hardware.usb.UsbConstants;
import android.hardware.usb.UsbDevice;
import android.hardware.usb.UsbManager;
import android.media.AudioAttributes;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioFocusRequest;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioMixerAttributes;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

public final class KitMedia extends Service {
    private static final String TAG = "zui-kit";
    private static final String CHANNEL = "media";
    private static final String ACTION = "action";
    private static final int CARD = 1;
    private static final int PAUSE_MS = 600_000;
    private static final int STOP_MS = 5_000;
    private static final int CHANGED = 16;
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final AudioAttributes MUSIC = new AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        .build();
    private static final AudioFocusRequest SOUND =
        new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(MUSIC)
            .setOnAudioFocusChangeListener(KitMedia::heard, MAIN)
            .build();
    private static final BroadcastReceiver UNPLUGGED = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            heard(AudioManager.AUDIOFOCUS_NONE);
        }
    };
    private static final AudioDeviceCallback OUTPUTS = new AudioDeviceCallback() {
        @Override
        public void onAudioDevicesAdded(AudioDeviceInfo[] added) {
            heard(CHANGED);
        }

        @Override
        public void onAudioDevicesRemoved(AudioDeviceInfo[] removed) {
            heard(CHANGED);
        }
    };
    static Context app;
    private static AudioDeviceInfo output;
    private static AudioDeviceInfo taken;
    private static boolean watched;
    private static String covered = "";
    private static Bitmap cover;
    private static MediaMetadata song;
    private static PlaybackState play;
    private static KitMedia live;
    private static boolean sounds;
    private final Runnable rest = this::end;
    private MediaSession session;
    private int started;

    static native void command(long action, long position);

    static native void heard(int change);

    static boolean focus(boolean on) {
        AudioManager audio = app.getSystemService(AudioManager.class);
        if (on && !sounds) {
            app.registerReceiver(UNPLUGGED,
                new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY));
        } else if (!on && sounds) {
            app.unregisterReceiver(UNPLUGGED);
            audio.abandonAudioFocusRequest(SOUND);
        }
        sounds = on;
        if (!on) return true;
        int answer = audio.requestAudioFocus(SOUND);
        Log.i(TAG, "audio focus: answer " + answer);
        return answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
    }

    static byte[] output() {
        AudioManager audio = app.getSystemService(AudioManager.class);
        if (!watched) audio.registerAudioDeviceCallback(OUTPUTS, MAIN);
        watched = true;
        List<AudioDeviceInfo> found = Build.VERSION.SDK_INT >= 33
            ? audio.getAudioDevicesForAttributes(MUSIC)
            : Arrays.asList(audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS));
        output = null;
        for (AudioDeviceInfo each : found) {
            if (output == null || !inside(each.getType())) output = each;
        }
        if (output == null) return new byte[0];
        int channels = 0;
        for (int count : output.getChannelCounts()) channels = Math.max(channels, count);
        StringBuilder text = new StringBuilder();
        text.append(output.getId()).append('\t').append(output.getType()).append('\t')
            .append(channels).append('\t').append(milliamps()).append('\t');
        for (AudioMixerAttributes mixer : exactMixers(audio)) {
            AudioFormat format = mixer.getFormat();
            text.append(format.getSampleRate()).append(':').append(format.getEncoding())
                .append(':').append(format.getChannelCount()).append(' ');
        }
        text.append('\t').append(output.getProductName());
        return text.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static boolean inside(int type) {
        return type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
            || type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            || type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE
            || type == AudioDeviceInfo.TYPE_TELEPHONY;
    }

    private static int milliamps() {
        UsbManager usb = app.getSystemService(UsbManager.class);
        if (usb == null || inside(output.getType())) return 0;
        for (UsbDevice device : usb.getDeviceList().values()) {
            for (int i = 0; i < device.getInterfaceCount(); i++) {
                int kind = device.getInterface(i).getInterfaceClass();
                if (kind == UsbConstants.USB_CLASS_AUDIO) {
                    return device.getConfiguration(0).getMaxPower();
                }
            }
        }
        return 0;
    }

    private static List<AudioMixerAttributes> exactMixers(AudioManager audio) {
        List<AudioMixerAttributes> found = new ArrayList<>();
        if (Build.VERSION.SDK_INT < 34) return found;
        for (AudioMixerAttributes mixer : audio.getSupportedMixerAttributes(output)) {
            boolean exact = mixer.getMixerBehavior()
                == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT;
            if (exact) found.add(mixer);
        }
        return found;
    }

    static boolean exact(int rate, int encoding, int channels) {
        AudioManager audio = app.getSystemService(AudioManager.class);
        if (Build.VERSION.SDK_INT < 34 || output == null) return false;
        if (rate == 0) return taken != null && audio.clearPreferredMixerAttributes(MUSIC, taken);
        for (AudioMixerAttributes mixer : exactMixers(audio)) {
            AudioFormat format = mixer.getFormat();
            if (format.getSampleRate() != rate || format.getEncoding() != encoding
                || format.getChannelCount() != channels) continue;
            taken = output;
            boolean set = audio.setPreferredMixerAttributes(MUSIC, taken, mixer);
            Log.i(TAG, "audio mixer: " + rate + " Hz, encoding " + encoding + ", set " + set);
            return set;
        }
        return false;
    }

    static void show(String title, String artist, String album, String art, int state,
            long actions, long position, long duration, float rate) {
        if (!art.equals(covered)) {
            covered = art;
            cover = art.isEmpty() ? null : BitmapFactory.decodeFile(art);
        }
        MediaMetadata nextSong = new MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
            .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, cover)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
            .build();
        PlaybackState nextPlay = new PlaybackState.Builder()
            .setActions(actions)
            .setState(state, position, rate)
            .build();
        MAIN.post(() -> accept(nextSong, nextPlay));
    }

    private static void accept(MediaMetadata nextSong, PlaybackState nextPlay) {
        song = nextSong;
        play = nextPlay;
        if (live != null) {
            live.apply();
        } else if (moving()) {
            try {
                app.startForegroundService(new Intent(app, KitMedia.class));
            } catch (IllegalStateException refused) {
                Log.w(TAG, "media service: not started, " + refused.getMessage());
            }
        }
    }

    private static boolean moving() {
        int state = play.getState();
        return state == PlaybackState.STATE_PLAYING || state == PlaybackState.STATE_BUFFERING;
    }

    @Override
    public void onCreate() {
        CharSequence name = getApplicationInfo().loadLabel(getPackageManager());
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_LOW));
        session = new MediaSession(this, TAG);
        session.setCallback(new Buttons());
        session.setActive(true);
        Log.i(TAG, "media service: on");
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int id) {
        started = id;
        live = this;
        apply();
        long action = intent.getLongExtra(ACTION, 0);
        if (action != 0) command(action, 0);
        return START_NOT_STICKY;
    }

    @Override
    public void onDestroy() {
        session.release();
        Log.i(TAG, "media service: off");
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void apply() {
        session.setMetadata(song);
        session.setPlaybackState(play);
        startForeground(CARD, card(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
        MAIN.removeCallbacks(rest);
        if (moving()) return;
        boolean paused = play.getState() == PlaybackState.STATE_PAUSED;
        MAIN.postDelayed(rest, paused ? PAUSE_MS : STOP_MS);
    }

    private void end() {
        live = null;
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelf(started);
    }

    private Notification card() {
        int fixed = PendingIntent.FLAG_IMMUTABLE;
        Intent open = getPackageManager().getLaunchIntentForPackage(getPackageName())
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        return new Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(song.getString(MediaMetadata.METADATA_KEY_TITLE))
            .setContentText(song.getString(MediaMetadata.METADATA_KEY_ARTIST))
            .setContentIntent(PendingIntent.getActivity(this, 0, open, fixed))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setStyle(new Notification.MediaStyle()
                .setMediaSession(session.getSessionToken())
                .setShowActionsInCompactView(0, 1, 2))
            .addAction(button(android.R.drawable.ic_media_previous, "Previous",
                PlaybackState.ACTION_SKIP_TO_PREVIOUS))
            .addAction(moving()
                ? button(android.R.drawable.ic_media_pause, "Pause", PlaybackState.ACTION_PAUSE)
                : button(android.R.drawable.ic_media_play, "Play", PlaybackState.ACTION_PLAY))
            .addAction(button(android.R.drawable.ic_media_next, "Next",
                PlaybackState.ACTION_SKIP_TO_NEXT))
            .build();
    }

    private Notification.Action button(int icon, String title, long action) {
        Intent intent = new Intent(this, KitMedia.class).putExtra(ACTION, action);
        PendingIntent press = PendingIntent.getService(
            this, (int) action, intent, PendingIntent.FLAG_IMMUTABLE);
        Icon image = Icon.createWithResource(this, icon);
        return new Notification.Action.Builder(image, title, press).build();
    }

    private static final class Buttons extends MediaSession.Callback {
        @Override
        public void onPlay() {
            command(PlaybackState.ACTION_PLAY, 0);
        }

        @Override
        public void onPause() {
            command(PlaybackState.ACTION_PAUSE, 0);
        }

        @Override
        public void onStop() {
            command(PlaybackState.ACTION_STOP, 0);
        }

        @Override
        public void onSkipToPrevious() {
            command(PlaybackState.ACTION_SKIP_TO_PREVIOUS, 0);
        }

        @Override
        public void onSkipToNext() {
            command(PlaybackState.ACTION_SKIP_TO_NEXT, 0);
        }

        @Override
        public void onSeekTo(long position) {
            command(PlaybackState.ACTION_SEEK_TO, position);
        }
    }
}
