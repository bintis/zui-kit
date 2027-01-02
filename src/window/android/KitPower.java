// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
package org.zui.kit;

import android.Manifest;
import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.BatteryManager;
import android.os.Build;
import android.os.PowerManager;

final class KitPower extends BroadcastReceiver {
    private static final int BATTERY = 0;
    private static final int METERED = 1;
    private static final int SAVER = 2;
    private static final int HOT = 3;
    private static final int OFFLINE = 5;
    private static final int LAN_DENIED = 6;
    static final int LOCAL_NETWORK = 5;
    private static final String LAN = Manifest.permission.ACCESS_LOCAL_NETWORK;
    private static KitPower watching;
    private static boolean asked;

    static void read(Activity kit) {
        if (Build.VERSION.SDK_INT < 37) return;
        boolean granted = kit.checkSelfPermission(LAN) == PackageManager.PERMISSION_GRANTED;
        KitActivity.power(LAN_DENIED, !granted);
    }

    static void ask(Activity kit) {
        if (asked) return;
        asked = true;
        kit.requestPermissions(new String[] {LAN}, LOCAL_NETWORK);
    }

    static void watch(Context app) {
        if (watching != null) return;
        watching = new KitPower();
        Intent charge = app.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        if (charge != null) {
            KitActivity.power(BATTERY, charge.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) == 0);
        }
        PowerManager power = app.getSystemService(PowerManager.class);
        KitActivity.power(SAVER, power.isPowerSaveMode());
        power.addThermalStatusListener(status ->
            KitActivity.power(HOT, status >= PowerManager.THERMAL_STATUS_SEVERE));
        IntentFilter changes = new IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED);
        changes.addAction(Intent.ACTION_POWER_CONNECTED);
        changes.addAction(Intent.ACTION_POWER_DISCONNECTED);
        app.registerReceiver(watching, changes);
        int allowed = app.checkSelfPermission(Manifest.permission.ACCESS_NETWORK_STATE);
        if (allowed != PackageManager.PERMISSION_GRANTED) return;
        ConnectivityManager networks = app.getSystemService(ConnectivityManager.class);
        networks.registerDefaultNetworkCallback(new ConnectivityManager.NetworkCallback() {
            private boolean wireless;

            @Override
            public void onCapabilitiesChanged(Network network, NetworkCapabilities found) {
                KitActivity.power(METERED,
                    !found.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED));
                boolean now = found.hasTransport(NetworkCapabilities.TRANSPORT_WIFI);
                if (now != wireless) KitActivity.power(OFFLINE, false);
                wireless = now;
            }

            @Override
            public void onLinkPropertiesChanged(Network network, LinkProperties found) {
                KitActivity.power(OFFLINE, false);
            }

            @Override
            public void onLost(Network network) {
                KitActivity.power(OFFLINE, true);
            }
        });
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (PowerManager.ACTION_POWER_SAVE_MODE_CHANGED.equals(intent.getAction())) {
            PowerManager power = context.getSystemService(PowerManager.class);
            KitActivity.power(SAVER, power.isPowerSaveMode());
        } else {
            boolean unplugged = Intent.ACTION_POWER_DISCONNECTED.equals(intent.getAction());
            KitActivity.power(BATTERY, unplugged);
        }
    }
}
