// Copyright (c) 2026 Bintis@Xiryn
// SPDX-License-Identifier: MIT
package org.zui.kit;

import android.Manifest;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.BatteryManager;
import android.os.PowerManager;

final class KitPower extends BroadcastReceiver {
    private static final int BATTERY = 0;
    private static final int METERED = 1;
    private static final int SAVER = 2;
    private static final int HOT = 3;
    private static KitPower watching;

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
            @Override
            public void onCapabilitiesChanged(Network network, NetworkCapabilities found) {
                KitActivity.power(METERED,
                    !found.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED));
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
